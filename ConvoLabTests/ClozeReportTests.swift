import XCTest
@testable import ConvoLab

final class ClozeReportTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    @MainActor
    func testReportingPersistsBeforeClosingAndNeverGradesTheWord() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let store = fixture.store
        let session = ClozeReviewSession()
        await session.begin(card: fixture.card, practice: false, store: store)
        let prompt = try XCTUnwrap(session.prompt)
        try session.report(store: store)
        let box = store.clozeStudy.outbox
        XCTAssertTrue(session.completed)
        XCTAssertEqual(session.completionMessage, "Example reported")
        XCTAssertTrue(box.state.prompts.isEmpty)
        XCTAssertTrue(store.cards.isEmpty)
        XCTAssertTrue(store.sessionCompletedCardIDs.isEmpty)
        XCTAssertEqual(try store.reviewOutbox.pendingDeliverableCount(), 0)
        XCTAssertEqual(box.state.progress[prompt.leaseID]?.cards["card"]?.state, fixture.card.state)
        XCTAssertEqual(box.state.progress[prompt.leaseID]?.requiresRefresh, true)
        let report = try XCTUnwrap(box.state.reports.first)
        XCTAssertEqual(report.contextID, prompt.event.contextId)
        XCTAssertEqual(report.attemptID, prompt.event.attemptId)
        XCTAssertTrue(ClozeLocalRetention.referencedLeases(box.state).contains(prompt.leaseID))
        box.deactivate()
        try box.activate(userID: 1)
        XCTAssertEqual(box.state.reports.first?.event, report.event)
        XCTAssertTrue(box.hasUnfinishedWork(targetID: "target"))
        XCTAssertThrowsError(try box.begin(targetID: "target", cardID: "card"))
        XCTAssertThrowsError(try box.grade(targetID: "target", rating: .good))
    }

    @MainActor
    func testReportUploadsAfterParentAndPlaybackAndWaitsForCanonicalSync() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let box = ClozeOfflineOutbox(api: client(), root: root)
        try box.activate(userID: 1)
        let parent = ClozeOfflineEvent(id: "phase", attemptId: "attempt", cardId: "card", contextId: "context",
            contextRevision: 1, kind: .review, shownAt: .now, timeZone: "UTC")
        try box.update {
            $0.pending = [.init(targetID: "target", leaseID: "lease", event: parent)]
            $0.playbacks = [.init(targetID: "target", leaseID: "lease", attemptID: "attempt",
                event: .init(id: "playback", surface: .answer, playedAt: .now))]
            $0.reports = [pending()]
        }
        respond()
        var order: [String] = []
        do {
            try await box.flush { outcome in
                order.append(outcome.status)
                if outcome.status == "reported" { throw APIClientError.rejected(status: 503, message: "Canonical sync unavailable") }
            }
            XCTFail("Expected reconciliation failure")
        } catch let APIClientError.rejected(status, _) { XCTAssertEqual(status, 503) }
        XCTAssertEqual(order, ["revealed", "recorded", "reported"])
        XCTAssertTrue(box.state.pending.isEmpty)
        XCTAssertTrue(box.state.playbacks.isEmpty)
        XCTAssertEqual(box.state.reports.first?.id, "report")
        XCTAssertNil(box.state.reports.first?.rejection)
        let restored = ClozeOfflineOutbox(api: client(), root: root)
        try restored.activate(userID: 1)
        try await restored.flush { _ in }
        XCTAssertTrue(restored.state.reports.isEmpty)
        XCTAssertEqual(restored.state.outcomes["attempt"]?.status, "revealed")
    }

    @MainActor
    func testInvalidAcknowledgementAndAccountSwitchRetainTheOriginalReport() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let box = ClozeOfflineOutbox(api: client(), root: root)
        try box.activate(userID: 1)
        try box.update { $0.reports = [pending()] }
        respond(contextID: "wrong")
        do {
            try await box.flush { _ in XCTFail("Mismatched acknowledgment must not reconcile") }
            XCTFail("Expected malformed acknowledgment")
        } catch APIClientError.invalidResponse {}
        XCTAssertEqual(box.state.reports.count, 1)
        XCTAssertNil(box.state.reports.first?.rejection)
        respond()
        do {
            try await box.flush { _ in try box.activate(userID: 2) }
            XCTFail("Expected account cancellation")
        } catch is CancellationError {}
        XCTAssertTrue(box.state.reports.isEmpty)
        try box.activate(userID: 1)
        XCTAssertEqual(box.state.reports.first?.id, "report")
    }

    @MainActor
    func testRejectedReportsRemainRecoverableAndTheirIdentityCannotChange() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let box = ClozeOfflineOutbox(api: client(), root: root)
        try box.activate(userID: 1)
        let report = pending()
        try box.update { $0.reports = [report] }
        XCTAssertThrowsError(try box.update { $0.reports.append(report) })
        let changed = ClozePendingReport(targetID: "other", leaseID: report.leaseID,
            attemptID: report.attemptID, contextID: report.contextID, event: report.event)
        XCTAssertThrowsError(try box.update { $0.reports = [changed] })
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!, Data())
        }
        try await box.flush { _ in XCTFail("Rejected report cannot reconcile") }
        XCTAssertNotNil(box.state.reports.first?.rejection)
        try box.retryRejected(attemptID: "attempt")
        XCTAssertNil(box.state.reports.first?.rejection)
        XCTAssertTrue(box.pendingTargetIDs.contains("target"))
    }

    @MainActor
    func testLegacySnapshotsAndMillisecondReportTimesRemainCompatible() throws {
        let event = pending().event
        let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(event)) as? [String: String])
        XCTAssertEqual(wire["reportedAt"], ISO8601Milliseconds.string(from: event.reportedAt))
        let encoded = try StorageCodec.encoder.encode(ClozeLocalSnapshot())
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "reports")
        let restored = try StorageCodec.decoder.decode(ClozeLocalSnapshot.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertTrue(restored.reports.isEmpty)
    }

    @MainActor
    private func respond(contextID: String = "context") {
        MockURLProtocol.handler = { request in
            let last = request.url?.lastPathComponent
            let body: String
            if last == "events" {
                body = "{\"outcome\":{\"attemptId\":\"attempt\",\"status\":\"revealed\",\"invalidatedReviewIds\":[]}}"
            } else if last == "playback" {
                body = "{\"outcome\":{\"activityId\":\"playback\",\"attemptId\":\"attempt\",\"status\":\"recorded\",\"invalidatedReviewIds\":[]}}"
            } else {
                body = "{\"outcome\":{\"activityId\":\"report\",\"attemptId\":\"attempt\",\"contextId\":\"\(contextID)\",\"status\":\"reported\",\"suppressed\":false,\"invalidatedReviewIds\":[]}}"
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
    }

    @MainActor
    private func pending() -> ClozePendingReport {
        .init(targetID: "target", leaseID: "lease", attemptID: "attempt", contextID: "context",
              event: .init(id: "report", reportedAt: ISO8601Milliseconds.canonicalDate(.now)))
    }

    @MainActor
    private func client() -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
    }
}
