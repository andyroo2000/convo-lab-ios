import XCTest
@testable import ConvoLab

final class ClozeOfflineOutboxTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.handler = nil
        MockURLProtocol.deferredHandler = nil
        super.tearDown()
    }

    @MainActor
    func testAcknowledgementRemainsPendingUntilCanonicalSyncSucceeds() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = client(status: 200)
        let outbox = ClozeOfflineOutbox(api: client, root: root)
        try outbox.activate(userID: 81)
        try outbox.update { $0.pending = [pending()] }
        do {
            try await outbox.flush { _ in throw APIClientError.rejected(status: 409, message: "canonical sync conflict") }
            XCTFail("Expected canonical synchronization to fail")
        } catch {}
        XCTAssertEqual(outbox.state.pending.count, 1)
        XCTAssertNil(outbox.state.pending.first?.rejection)
        let restored = ClozeOfflineOutbox(api: client, root: root)
        try restored.activate(userID: 81)
        XCTAssertEqual(restored.state.pending.first?.event.id, "receipt")
        try await restored.flush { _ in }
        XCTAssertTrue(restored.state.pending.isEmpty)
        XCTAssertEqual(restored.state.outcomes["attempt"]?.status, "graded")
    }

    @MainActor
    func testPermanentRejectionIsRetainedAndAccountSwitchCannotRemoveIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let outbox = ClozeOfflineOutbox(api: client(status: 409), root: root)
        try outbox.activate(userID: 82)
        try outbox.update { $0.pending = [pending()] }
        try await outbox.flush { _ in XCTFail("Rejected events must not be reconciled as accepted") }
        XCTAssertNotNil(outbox.state.pending.first?.rejection)
        try outbox.activate(userID: 83)
        XCTAssertTrue(outbox.state.pending.isEmpty)
        try outbox.activate(userID: 82)
        XCTAssertNotNil(outbox.state.pending.first?.rejection)
    }

    @MainActor
    func testAccountChangeDuringCanonicalSyncKeepsOldAccountsReceipt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let outbox = ClozeOfflineOutbox(api: client(status: 200), root: root)
        try outbox.activate(userID: 84)
        try outbox.update { $0.pending = [pending()] }
        do {
            try await outbox.flush { _ in try outbox.activate(userID: 85) }
            XCTFail("Account change must cancel the prior acknowledgement")
        } catch is CancellationError {}
        XCTAssertEqual(outbox.activeUserID, 85)
        XCTAssertTrue(outbox.state.pending.isEmpty)
        try outbox.activate(userID: 84)
        XCTAssertEqual(outbox.state.pending.first?.event.id, "receipt")
    }

    @MainActor
    private func client(status: Int) -> APIClient {
        MockURLProtocol.handler = { request in
            let body = status == 200
                ? #"{"outcome":{"attemptId":"attempt","status":"graded","reason":null,"invalidatedReviewIds":[]}}"#
                : #"{"message":"conflicting frozen attempt"}"#
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
    }

    @MainActor
    private func pending() -> ClozePendingUpload {
        let event = ClozeOfflineEvent(id: "receipt", attemptId: "attempt", cardId: "card", contextId: nil,
                                     contextRevision: nil, kind: .audio, shownAt: .now, timeZone: "America/New_York")
        return ClozePendingUpload(targetID: "target", leaseID: "lease", event: event)
    }
}
