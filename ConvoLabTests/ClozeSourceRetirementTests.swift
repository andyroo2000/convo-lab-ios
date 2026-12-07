import XCTest
@testable import ConvoLab

final class ClozeSourceRetirementTests: XCTestCase {
    override func tearDown() { MockURLProtocol.handler = nil; super.tearDown() }

    @MainActor
    func testPreviewUsesCanonicalSourceAndRecordsExposureBeforeShowingIt() async throws {
        let (fixture, editor, source) = try setup()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try mockPreview(fixture, source)
        let before = fixture.store.clozeStudy.outbox.state.pending.count
        let retirement = ClozeSourceRetirement(editor: editor)
        await retirement.preview()
        XCTAssertNil(editor.error)
        XCTAssertEqual(retirement.plan?.source.reviewCardID, "source")
        XCTAssertEqual(retirement.plan?.policyVersion, 1)
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.pending.count, before + 1)
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.pending.last?.event.kind, .preview)
        XCTAssertEqual(try fixture.store.reviewOutbox.pendingDeliverableCount(), 0)
    }

    @MainActor
    func testRetirementPublicationPersistsExactChoicesBeforeAnUncertainResponse() async throws {
        let (fixture, editor, source) = try setup()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try mockPreview(fixture, source)
        let retirement = ClozeSourceRetirement(editor: editor)
        await retirement.preview()
        MockURLProtocol.handler = { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
            XCTAssertEqual(body["retireSource"] as? Bool, true)
            XCTAssertEqual(body["retireSameSenseConfirmed"] as? Bool, true)
            XCTAssertEqual(body["expectedPolicyVersion"] as? Int, 1)
            XCTAssertEqual(body["expectedVersion"] as? Int, 2)
            throw URLError(.networkConnectionLost)
        }
        await retirement.publish()
        let pending = try XCTUnwrap(editor.selected?.pendingChange)
        XCTAssertEqual(pending.retireSource, true)
        XCTAssertEqual(pending.expectedPolicyVersion, 1)
        XCTAssertEqual(try editor.storage.load().first?.pendingChange, pending)
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.progress["lease"]?.requiresRefresh == true)
    }

    @MainActor
    func testStaleSourceAndEditedDraftCannotBeApproved() async throws {
        let (fixture, editor, source) = try setup()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let draft = try XCTUnwrap(editor.selected)
        var changed = draft
        changed.content.sourceRevision = 9
        XCTAssertThrowsError(try ClozeSourceRetirementPlan.make(draft: changed, source: source, target: fixture.lease.snapshot.target))
        try mockPreview(fixture, source)
        let retirement = ClozeSourceRetirement(editor: editor)
        await retirement.preview()
        var content = draft.content
        content.sentence = "Different unsaved sentence"
        editor.edit(content)
        MockURLProtocol.handler = { _ in XCTFail("Unsaved changes cannot publish retirement"); throw URLError(.badURL) }
        await retirement.publish()
        XCTAssertNotNil(editor.error)
        XCTAssertNil(editor.selected?.pendingChange)
    }

    @MainActor
    func testFailedSourceFetchNeverShowsAPlan() async throws {
        let (fixture, editor, _) = try setup()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        MockURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        let retirement = ClozeSourceRetirement(editor: editor)
        await retirement.preview()
        XCTAssertNil(retirement.plan)
        XCTAssertNotNil(editor.error)
    }

    @MainActor
    private func setup() throws -> (ClozeReviewFixture, ClozeContextEditorSession, StudyCard) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let api = APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
        api.setAccessToken("owner")
        let fixture = try ClozeReviewFixture(client: api)
        let source = StudyCard(id: "legacy", syncId: "source", noteId: nil, revision: 8, cardType: "cloze", prompt: .object([:]),
            answer: .object(["restoredText": .string("雨です。")]), state: fixture.card.state, answerAudioSource: nil,
            createdAt: .now, updatedAt: .now)
        let content = ClozeContextContent(sentence: "雨です。", sourceCardID: "source", sourceRevision: 8)
        let context = ClozeEditableContext(id: "context", targetId: "target", revision: 0, editorVersion: 2, draft: content)
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        try editor.persist(.init(context: context, content: content))
        editor.selectedID = context.id
        return (fixture, editor, source)
    }

    @MainActor
    private func mockPreview(_ fixture: ClozeReviewFixture, _ source: StudyCard) throws {
        let targetData = try StorageCodec.encoder.encode(fixture.lease.snapshot.target)
        let sourceData = try StorageCodec.encoder.encode(source)
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer owner")
            let payload: Data
            if request.url?.path == "/api/study/cloze-pilot" {
                payload = Data("{\"targets\":[".utf8) + targetData + Data("]}".utf8)
            } else {
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
                XCTAssertEqual(body["ids"] as? [String], ["source"])
                payload = Data("{\"cards\":[".utf8) + sourceData + Data("]}".utf8)
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, payload)
        }
    }
}
