import Foundation
import XCTest
@testable import ConvoLab

@MainActor
final class JournalDocumentModelTests: XCTestCase {
    private var root: URL!
    private var api: APIClient!
    private var entry: JournalEntryModel!
    private let analysisID = "01arz3ndektsv4rrffq69g5faw"

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        api = APIClient(baseURL: URL(string: "https://journal.test")!, session: URLSession(configuration: configuration))
        api.setAccessToken("journal-token")
        let store = JournalStore(api: api, userID: 1, storageRoot: root)
        let draft = try store.create()
        entry = JournalEntryModel(id: draft.id, store: store)
        await entry.load()
        entry.analysis = JournalAnalysis(id: analysisID, sourceVersion: 1, status: .ready, result: nil, error: nil,
            updatedAt: "now", replyRevision: 2, correctedDocument: .init(text: "Edited", reading: "Edited", suggestions: [.init(id: analysisID + ":0", applied: false)]))
        MockURLProtocol.deferredHandler = nil
    }

    override func tearDown() async throws {
        MockURLProtocol.handler = nil
        MockURLProtocol.deferredHandler = nil
        try? FileManager.default.removeItem(at: root)
    }

    func testPendingReplyAndMissingSuggestionDoNotSendRequests() async {
        MockURLProtocol.handler = { _ in XCTFail("No request expected"); throw URLError(.cancelled) }
        let model = JournalDocumentModel(entry: entry)
        let missing = await model.toggle(.init(id: "missing", applied: false))
        XCTAssertFalse(missing)
        entry.analysis?.pendingReplyId = "pending"
        let blocked = await model.save(payload())
        XCTAssertFalse(blocked)
    }

    func testFinalRecoveryIsBoundToTheOriginalRevisionAndRemovedWithTheEntry() throws {
        let analysis = try XCTUnwrap(entry.analysis)
        let edit = JournalFinalEdit(analysis: analysis, entry: entry)
        edit.text = "今朝の散歩"
        edit.flush()
        XCTAssertEqual(JournalFinalEdit(analysis: analysis, entry: entry).text, edit.text)
        entry.analysis?.replyRevision = 8
        let changed = JournalFinalEdit(analysis: try XCTUnwrap(entry.analysis), entry: entry)
        XCTAssertTrue(changed.stale)
        XCTAssertFalse(changed.canSave)
        XCTAssertEqual(changed.text, edit.text)
        try entry.store.storage.discardAnswers(id: entry.id)
        XCTAssertEqual(JournalFinalEdit(analysis: analysis, entry: entry).text, "Edited")
    }

    func testUnreadableFinalIsPreservedAcrossEditsAndCancellation() async throws {
        let analysis = try XCTUnwrap(entry.analysis)
        let id = entry.id.lowercased()
        let file = entry.store.storage.directory.appending(path: "answers/\(id)/final-\(id).json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data("unfinished".utf8)
        try bytes.write(to: file)
        let edit = JournalFinalEdit(analysis: analysis, entry: entry)
        XCTAssertTrue(edit.notice.contains("Copy your writing"))
        edit.text = "新しい文"
        edit.flush()
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        edit.finish(JournalDocumentModel(entry: entry))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testMissingRevisionDoesNotPromiseLocalRecovery() throws {
        entry.analysis?.replyRevision = nil
        let edit = JournalFinalEdit(analysis: try XCTUnwrap(entry.analysis), entry: entry)
        XCTAssertFalse(edit.canSave)
        XCTAssertTrue(edit.notice.contains("Copy your writing"))
    }

    // Swift 6.2 needs a task context for actor-isolated teardown (swiftlang/swift#87316).
    func testCancellingFinalEditRetiresPendingWrites() async throws {
        let analysis = try XCTUnwrap(entry.analysis)
        let edit = JournalFinalEdit(analysis: analysis, entry: entry)
        edit.text = "一"
        edit.flush()
        edit.text = "二"
        edit.finish(JournalDocumentModel(entry: entry))
        edit.flush()
        XCTAssertEqual(JournalFinalEdit(analysis: analysis, entry: entry).text, "Edited")
        // A delayed write must not resurrect the discarded text after the 200 ms debounce.
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(JournalFinalEdit(analysis: analysis, entry: entry).text, "Edited")
    }

    func testStaleSuggestionUsesTheCurrentAppliedState() async throws {
        let response = try XCTUnwrap(entry.analysis)
        MockURLProtocol.handler = { request in
            let input = try JSONDecoder().decode(JournalSuggestionTestPayload.self, from: Self.body(request))
            XCTAssertTrue(input.applied)
            XCTAssertEqual(input.expectedRevision, 2)
            return try Self.response(request, analysis: response)
        }
        let result = await JournalDocumentModel(entry: entry).toggle(.init(id: analysisID + ":0", applied: true))
        XCTAssertTrue(result)
    }

    func testOlderResponseCannotReplaceNewerRefreshAndBusyPreventsDuplicateSave() async throws {
        let response = try Self.response(URLRequest(url: URL(string: "https://journal.test")!), analysis: XCTUnwrap(entry.analysis))
        let deferred = delayedResponse()
        let model = JournalDocumentModel(entry: entry)
        let input = payload()
        let task = Task { await model.save(input) }
        await deferred.waitUntilPending()
        let duplicate = await model.save(input)
        XCTAssertFalse(duplicate)
        entry.analysis?.replyRevision = 9
        deferred.succeed(with: response)
        let saved = await task.value
        XCTAssertFalse(saved)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(entry.analysis?.replyRevision, 9)
    }

    func testAccountSwitchRejectsLateResponseWithoutChangingTheEntry() async throws {
        let response = try Self.response(URLRequest(url: URL(string: "https://journal.test")!), analysis: XCTUnwrap(entry.analysis))
        let deferred = delayedResponse()
        let model = JournalDocumentModel(entry: entry)
        let input = payload()
        let task = Task { await model.save(input) }
        await deferred.waitUntilPending()
        api.setAccessToken("another-account")
        deferred.succeed(with: response)
        let saved = await task.value
        XCTAssertFalse(saved)
        XCTAssertEqual(entry.analysis?.replyRevision, 2)
        XCTAssertNotNil(model.errorMessage)
    }

    func testFailureRefreshesAndKeepsAnActionableError() async {
        let refreshed = expectation(description: "Refresh after conflict")
        MockURLProtocol.handler = { request in
            if request.httpMethod == "GET" { refreshed.fulfill() }
            return (HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!, Data(#"{"message":"Changed elsewhere"}"#.utf8))
        }
        let model = JournalDocumentModel(entry: entry)
        let saved = await model.save(payload())
        XCTAssertFalse(saved)
        await fulfillment(of: [refreshed], timeout: 2)
        XCTAssertNotNil(model.errorMessage)
    }

    func testFinalEditKeepsTextAndOpeningRevisionAfterConflictingSave() async throws {
        let edit = JournalFinalEdit(analysis: try XCTUnwrap(entry.analysis))
        edit.text = "My writing"
        let model = JournalDocumentModel(entry: entry)
        MockURLProtocol.handler = { request in
            if request.httpMethod != "GET" {
                let body = try JSONSerialization.jsonObject(with: Self.body(request)) as! [String: Any]
                XCTAssertEqual(body["text"] as? String, "My writing")
                XCTAssertEqual(body["expectedRevision"] as? Int, 2)
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))
        }
        let first = await edit.save(model)
        XCTAssertFalse(first)
        XCTAssertEqual(edit.text, "My writing")
        entry.analysis?.replyRevision = 9
        let retried = await edit.save(model)
        XCTAssertFalse(retried)
        XCTAssertEqual(edit.text, "My writing")
    }

    func testFinalEditUsesReturnedDocumentAndSkipsUnchangedSave() async throws {
        let edit = JournalFinalEdit(analysis: try XCTUnwrap(entry.analysis))
        let model = JournalDocumentModel(entry: entry)
        MockURLProtocol.handler = { _ in XCTFail("Unchanged text must not send a request"); throw URLError(.cancelled) }
        let unchanged = await edit.save(model)
        XCTAssertTrue(unchanged)
        edit.text = "New final"
        var response = try XCTUnwrap(entry.analysis)
        response.replyRevision = 3
        response.correctedDocument = .init(text: "New final", reading: "New final", suggestions: [])
        let savedAnalysis = response
        MockURLProtocol.handler = { request in try Self.response(request, analysis: savedAnalysis) }
        let saved = await edit.save(model)
        XCTAssertTrue(saved)
        XCTAssertEqual(entry.analysis?.correctedText, "New final")
        XCTAssertEqual(entry.analysis?.replyRevision, 3)
        edit.text = "  \n"
        XCTAssertFalse(edit.canSave)
    }

    func testFinalTextLimitMatchesWebForEmoji() throws {
        let edit = JournalFinalEdit(analysis: try XCTUnwrap(entry.analysis))
        edit.text = String(repeating: "😀", count: 15_000)
        XCTAssertTrue(edit.canSave)
        edit.text += "😀"
        XCTAssertFalse(edit.canSave)
    }

    private func delayedResponse() -> LockedDeferredResponse {
        let deferred = LockedDeferredResponse()
        MockURLProtocol.deferredHandler = { _, completion in deferred.hold(completion) }
        return deferred
    }

    private func payload() -> JournalCorrectedPayload {
        .init(analysisId: analysisID, expectedRevision: 2, text: "Edited")
    }

    nonisolated private static func response(_ request: URLRequest, analysis: JournalAnalysis) throws -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, try JSONEncoder().encode(JournalResource(data: analysis)))
    }

    nonisolated private static func body(_ request: URLRequest) throws -> Data {
        if let body = request.httpBody { return body }
        let stream = try XCTUnwrap(request.httpBodyStream)
        stream.open(); defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

nonisolated private struct JournalSuggestionTestPayload: Decodable {
    let applied: Bool
    let expectedRevision: Int
}
