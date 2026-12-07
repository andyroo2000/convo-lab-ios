import XCTest
@testable import ConvoLab

final class ClozeContextAuthoringTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    @MainActor
    func testExactOccurrenceUsesServerUnicodeOffsetsAndDoesNotExposeAnotherOccurrence() throws {
        var content = ClozeContextContent(sentence: "😀日本から日本に来ました。")
        XCTAssertTrue(content.selectOccurrence("日本", at: 1))
        XCTAssertEqual(content.blankStart, 5)
        XCTAssertEqual(content.blankLength, 2)
        XCTAssertEqual(content.expectedAnswer, "日本")
        XCTAssertFalse(content.selectOccurrence("日本", at: 2))
        XCTAssertEqual(content.blankStart, 5)
        content.blankLength = Int.max
        XCTAssertNil(content.blankRange)
        content.blankLength = 2
        content.blankStart = -1
        XCTAssertNil(content.expectedAnswer)
        var combined = ClozeContextContent(sentence: "か\u{3099}く、書く。")
        XCTAssertTrue(combined.selectOccurrence("書く", at: 0))
        XCTAssertEqual(combined.blankStart, 4)
    }

    @MainActor
    func testDraftSurvivesRelaunchWithStableGenerationAndMutationAndIsAccountScoped() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ClozeContextDraftStorage(userID: 1, targetID: "target", root: root)
        var draft = localDraft()
        draft.generation = .init(id: "job", expectedVersion: 3, kind: .speech)
        draft.pendingChange = .init(action: .preview, expectedVersion: 3, previewId: "preview")
        try storage.save(draft)
        let restored = try ClozeContextDraftStorage(userID: 1, targetID: "target", root: root).load()
        XCTAssertEqual(restored, [draft])
        XCTAssertTrue(try ClozeContextDraftStorage(userID: 2, targetID: "target", root: root).load().isEmpty)
        XCTAssertTrue(try ClozeContextDraftStorage(userID: 1, targetID: "other", root: root).load().isEmpty)
        XCTAssertThrowsError(try ClozeContextDraftStorage(userID: 1, targetID: "other", root: root).save(draft))
        draft.content.cue = "postpone"
        try storage.save(draft)
        XCTAssertEqual(try storage.load().count, 1)
        try storage.remove(contextID: draft.context.id)
        XCTAssertTrue(try storage.load().isEmpty)
    }

    @MainActor
    func testCorruptDraftCannotBeSilentlyOverwritten() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ClozeContextDraftStorage(userID: 1, targetID: "target", root: root)
        try storage.save(localDraft())
        let damaged = Data("incomplete document".utf8)
        try damaged.write(to: storage.file)
        XCTAssertThrowsError(try storage.load())
        XCTAssertThrowsError(try storage.save(localDraft()))
        XCTAssertEqual(try Data(contentsOf: storage.file), damaged)
    }

    @MainActor
    func testRepositoryUsesCapturedTokenAndCanonicalFieldsAndRejectsWrongContext() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let api = APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
        api.setAccessToken("different-account")
        let repository = ClozeContextRepository(api: api, token: "original-account")
        let context = localDraft().context
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer original-account")
            XCTAssertEqual(request.httpMethod, "PUT")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
            XCTAssertEqual(body["expectedVersion"] as? Int, 3)
            let content = try XCTUnwrap(body["content"] as? [String: Any])
            XCTAssertEqual(content["blank_start"] as? Int, 5)
            XCTAssertNil(content["blankStart"])
            let encoded = try JSONEncoder().encode(context)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data("{\"context\":".utf8) + encoded + Data("}".utf8))
        }
        var content = ClozeContextContent(sentence: "😀日本から日本に来ました。")
        XCTAssertTrue(content.selectOccurrence("日本", at: 1))
        let input = ClozeContextChange(action: .save, expectedVersion: 3, content: content)
        let result = try await repository.change(targetID: "target", contextID: "context", input: input)
        XCTAssertEqual(result, context)
        do {
            _ = try await repository.change(targetID: "target", contextID: "wrong", input: input)
            XCTFail("Mismatched context must not replace a local draft")
        } catch APIClientError.invalidResponse {}
    }

    @MainActor
    private func localDraft() -> ClozeContextLocalDraft {
        let content = ClozeContextContent(sentence: "雨で試合を延期しました。")
        return .init(context: .init(id: "context", targetId: "target", revision: 1, editorVersion: 3,
            draft: content, published: nil), content: content)
    }
}
