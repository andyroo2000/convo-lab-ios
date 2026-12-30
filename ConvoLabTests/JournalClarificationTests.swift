import Foundation
import XCTest
@testable import ConvoLab

@MainActor
final class JournalClarificationTests: XCTestCase {
    private var api: APIClient!
    private let entry = JournalEntry(id: "01arz3ndektsv4rrffq69g5fav", body: "映画を見た。", entryDate: "2026-11-12", version: 3, createdAt: "now", updatedAt: "now")
    private let sessionID = "01arz3ndektsv4rrffq69g5faw"

    override func setUp() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        api = APIClient(baseURL: URL(string: "https://journal.test")!, session: URLSession(configuration: config))
        api.setAccessToken("journal")
        MockURLProtocol.deferredHandler = nil
    }
    override func tearDown() async throws {
        MockURLProtocol.handler = nil
        MockURLProtocol.deferredHandler = nil
    }

    func testCustomWritingReturnsAfterBackAndClearsAfterAcceptance() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = JournalDraftStorage(userID: 1, root: root)
        let model = JournalClarificationModel(service: JournalService(api: api), storage: storage)
        defer { model.cancel() }
        respond("waiting", question: "Who?")
        let first = Task { await model.begin(entry) }
        try await waitUntil { model.state?.question != nil && !model.busy }
        model.storeCustomAnswer("父です")
        model.cancel()
        _ = await first.value
        let second = Task { await model.begin(entry) }
        try await waitUntil { model.state?.question != nil && !model.busy }
        XCTAssertEqual(model.customAnswer(), "父です")
        respond("waiting", question: "When?")
        model.answer("父です")
        try await waitUntil { model.state?.question?.prompt == "When?" && !model.busy }
        XCTAssertEqual(model.customAnswer(), "")
        model.cancel()
        _ = await second.value
    }

    func testQuestionsReplaceEachOtherBeforeResolving() async throws {
        respond("waiting", question: "Who was driving?")
        let model = JournalClarificationModel(service: JournalService(api: api))
        defer { model.cancel() }
        let completion = Task { await model.begin(entry) }
        try await waitUntil { model.state?.question?.prompt == "Who was driving?" && !model.busy }
        respond("waiting", question: "Were you or Molly driving?")
        model.answer("Yes")
        try await waitUntil { model.state?.question?.prompt == "Were you or Molly driving?" && !model.busy }
        XCTAssertTrue(model.active)
        respond("waiting", question: "Which scene was unclear?")
        model.answer("I was driving")
        XCTAssertEqual(model.lastAnswer, "I was driving")
        try await waitUntil { model.state?.question?.prompt == "Which scene was unclear?" && !model.busy }
        respond("resolved")
        model.answer("The last scene")
        try await waitUntil { !model.active }
        let result = await completion.value
        XCTAssertEqual(result, sessionID)
        XCTAssertFalse(model.active)
        XCTAssertNil(model.state)
        XCTAssertEqual(model.lastAnswer, "The last scene")
        model.cancel()
        XCTAssertNil(model.lastAnswer)
    }

    func testFailureCanRetryWithoutCompletingSubmission() async throws {
        respond("failed", error: "Try again")
        let model = JournalClarificationModel(service: JournalService(api: api))
        defer { model.cancel() }
        let completion = Task { await model.begin(entry) }
        try await waitUntil { model.errorMessage != nil && !model.busy }
        XCTAssertTrue(model.active)
        respond("resolved")
        model.retry()
        try await waitUntil { !model.active }
        let result = await completion.value
        XCTAssertEqual(result, sessionID)
    }

    func testRetryResendsTheSameAnswerAfterNetworkFailure() async throws {
        respond("waiting", question: "Who was driving?")
        let model = JournalClarificationModel(service: JournalService(api: api))
        defer { model.cancel() }
        let completion = Task { await model.begin(entry) }
        try await waitUntil { model.state != nil && !model.busy }
        MockURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        model.answer("Molly searched while I drove")
        try await waitUntil { model.errorMessage != nil && !model.busy }
        MockURLProtocol.handler = { request in
            XCTAssertTrue(request.url!.path.hasSuffix("/answer"))
            let body = try Self.body(request)
            XCTAssertEqual(body["answer"] as? String, "Molly searched while I drove")
            XCTAssertEqual(body["questionId"] as? String, "01arz3ndektsv4rrffq69g5fax")
            return Self.response(request, json: #"{"data":{"id":"01arz3ndektsv4rrffq69g5faw","sourceVersion":3,"revision":1,"status":"resolved","question":null,"error":null,"updatedAt":"now"}}"#)
        }
        model.retry()
        try await waitUntil { !model.active }
        let result = await completion.value
        XCTAssertEqual(result, sessionID)
    }

    func testCancelPreservesNoPendingContinuation() async throws {
        respond("waiting", question: "Who was driving?")
        let model = JournalClarificationModel(service: JournalService(api: api))
        defer { model.cancel() }
        let completion = Task { await model.begin(entry) }
        try await waitUntil { model.state != nil && !model.busy }
        model.cancel()
        try await waitUntil { !model.active }
        let result = await completion.value
        XCTAssertNil(result)
        XCTAssertFalse(model.active)
        respond("resolved")
        let retried = await model.begin(entry)
        XCTAssertEqual(retried, sessionID)
    }

    func testWrongVersionCannotCompleteAndChangedAccountCannotRetry() async throws {
        respond("resolved", version: 2)
        let model = JournalClarificationModel(service: JournalService(api: api))
        defer { model.cancel() }
        let completion = Task { await model.begin(entry) }
        try await waitUntil { model.errorMessage != nil && !model.busy }
        XCTAssertTrue(model.active)
        api.setAccessToken("someone-else")
        model.retry()
        try await waitUntil { model.errorMessage?.contains("session changed") == true && !model.busy }
        model.cancel()
        try await waitUntil { !model.active }
        let result = await completion.value
        XCTAssertNil(result)
    }

    func testExpiredSessionOffersRecoveryWithoutRepeatingRequests() async throws {
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))
        }
        let model = JournalClarificationModel(service: JournalService(api: api))
        defer { model.cancel() }
        let completion = Task { await model.begin(entry) }
        try await waitUntil { model.errorMessage != nil && !model.busy }
        XCTAssertFalse(model.canRetry)
        XCTAssertTrue(model.errorMessage?.contains("sign in again") == true)
        MockURLProtocol.handler = { _ in XCTFail("Do not repeat an expired-session request"); throw URLError(.cancelled) }
        model.retry()
        model.cancel()
        try await waitUntil { !model.active }
        let result = await completion.value
        XCTAssertNil(result)
    }

    func testRequestsSendVersionQuestionAnswerAndResolvedID() async throws {
        let service = JournalService(api: api)
        respond("waiting", question: "Who was driving?")
        let state = try await service.startClarification(entry)
        MockURLProtocol.handler = { request in
            let body = try Self.body(request)
            XCTAssertEqual(body["expectedVersion"] as? Int, 3)
            XCTAssertEqual(body["questionId"] as? String, "01arz3ndektsv4rrffq69g5fax")
            XCTAssertEqual(body["answer"] as? String, "I was driving")
            XCTAssertTrue(request.url!.path.hasSuffix("/clarification/01arz3ndektsv4rrffq69g5faw/answer"))
            return Self.response(request, json: #"{"data":{"id":"01arz3ndektsv4rrffq69g5faw","sourceVersion":3,"revision":1,"status":"resolved","question":null,"error":null,"updatedAt":"now"}}"#)
        }
        _ = try await service.answerClarification(entry, state: state, answer: "I was driving")
        MockURLProtocol.handler = { request in
            let body = try Self.body(request)
            XCTAssertEqual(body["expectedVersion"] as? Int, 3)
            XCTAssertEqual(body["clarificationId"] as? String, "01arz3ndektsv4rrffq69g5faw")
            return Self.response(request, json: #"{"data":{"id":"01arz3ndektsv4rrffq69g5fay","sourceVersion":3,"status":"queued","result":null,"error":null,"updatedAt":"now"}}"#)
        }
        _ = try await service.submit(entry, clarificationID: sessionID)
    }

    private func respond(_ status: String, question: String? = nil, error: String? = nil, version: Int = 3) {
        let data: [String: Any] = ["id": sessionID, "sourceVersion": version, "revision": 0, "status": status,
            "question": question.map { ["id": "01arz3ndektsv4rrffq69g5fax", "prompt": $0, "choices": ["Me", "Molly"]] } as Any? ?? NSNull(), "error": error as Any? ?? NSNull(), "updatedAt": "now"]
        let encoded = try! JSONSerialization.data(withJSONObject: ["data": data])
        MockURLProtocol.handler = { request in (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, encoded) }
    }
    func testStateWaitThrowsOnTimeoutInsteadOfContinuingWithPendingWork() async throws {
        do {
            try await waitUntil(timeout: .milliseconds(20)) { false }
            XCTFail("An unmet condition must stop the test")
        } catch WaitFailure.timedOut { }
    }

    private enum WaitFailure: Error { case timedOut }

    private func waitUntil(timeout: Duration = .seconds(10), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw WaitFailure.timedOut
    }
    nonisolated private static func response(_ request: URLRequest, json: String) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
    }
    nonisolated private static func body(_ request: URLRequest) throws -> [String: Any] {
        if let data = request.httpBody { return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]) }
        let stream = try XCTUnwrap(request.httpBodyStream)
        stream.open(); defer { stream.close() }
        var bytes = [UInt8](repeating: 0, count: 8192)
        let count = stream.read(&bytes, maxLength: bytes.count)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bytes.prefix(max(0, count)))) as? [String: Any])
    }
}
