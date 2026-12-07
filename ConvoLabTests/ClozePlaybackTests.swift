import XCTest
@testable import ConvoLab

final class ClozePlaybackTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.handler = nil
        MockURLProtocol.deferredHandler = nil
        super.tearDown()
    }

    @MainActor
    func testPlaybackUsesFrozenAudioAndPreservesExposureAcrossRelaunch() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let box = ClozeOfflineOutbox(api: client(), root: root)
        try box.activate(userID: 1)
        let lease = try fixture()
        try box.cache(lease)
        let at = lease.issuedAt.addingTimeInterval(1.123456)
        _ = try box.begin(targetID: "target", cardID: "card", at: at)
        XCTAssertThrowsError(try box.recordPlayback(targetID: "target", surface: .answer, at: at))
        XCTAssertThrowsError(try box.recordPlayback(targetID: "target", surface: .prompt, at: at))
        _ = try box.reveal(targetID: "target", at: at)
        let event = try box.recordPlayback(targetID: "target", surface: .answer, at: at.addingTimeInterval(1))
        XCTAssertEqual(event.playedAt, ISO8601Milliseconds.canonicalDate(at.addingTimeInterval(1)))
        let restored = ClozeOfflineOutbox(api: client(), root: root)
        try restored.activate(userID: 1)
        XCTAssertEqual(restored.state.playbacks.first?.event, event)
        let result = try restored.grade(targetID: "target", rating: .good, at: at.addingTimeInterval(2))
        XCTAssertFalse(result.practice)
        XCTAssertFalse(try XCTUnwrap(restored.state.progress[lease.id]).separated(cardID: "sibling", at: at.addingTimeInterval(3)))
        XCTAssertTrue(restored.hasUnfinishedWork(targetID: "target"))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let wire = try JSONSerialization.jsonObject(with: encoder.encode(event)) as? [String: String]
        XCTAssertEqual(wire?["playedAt"], ISO8601Milliseconds.string(from: event.playedAt))
    }

    @MainActor
    func testPlaybackUploadsAfterParentAndWaitsForCanonicalSyncBeforeRemoval() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let box = ClozeOfflineOutbox(api: client(), root: root)
        try box.activate(userID: 1)
        let playback = pending()
        let parent = ClozeOfflineEvent(id: "parent", attemptId: "attempt", cardId: "card", contextId: nil,
            contextRevision: nil, kind: .review, shownAt: .now, timeZone: "UTC")
        try box.update {
            $0.pending = [.init(targetID: "target", leaseID: "lease", event: parent)]
            $0.playbacks = [playback]
        }
        MockURLProtocol.handler = { request in
            let recorded = request.url?.lastPathComponent == "playback"
            let body = recorded ? "{\"outcome\":{\"activityId\":\"playback\",\"attemptId\":\"attempt\",\"status\":\"recorded\",\"invalidatedReviewIds\":[]}}"
                : "{\"outcome\":{\"attemptId\":\"attempt\",\"status\":\"revealed\",\"invalidatedReviewIds\":[]}}"
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        var order: [String] = []
        do {
            try await box.flush { outcome in
                order.append(outcome.status)
                if outcome.status == "recorded" { throw APIClientError.rejected(status: 503, message: "sync unavailable") }
            }
            XCTFail("Expected sync failure")
        } catch let APIClientError.rejected(status, _) { XCTAssertEqual(status, 503) }
        XCTAssertEqual(order, ["revealed", "recorded"])
        XCTAssertTrue(box.state.pending.isEmpty)
        XCTAssertEqual(box.state.playbacks.first?.id, playback.id)
        XCTAssertNil(box.state.playbacks.first?.rejection)
        let restored = ClozeOfflineOutbox(api: client(), root: root)
        try restored.activate(userID: 1)
        try await restored.flush { _ in }
        XCTAssertTrue(restored.state.playbacks.isEmpty)
        XCTAssertEqual(restored.state.outcomes["attempt"]?.status, "revealed")
    }

    @MainActor
    func testRejectedPlaybackIsPreservedAndCannotChangeIdentityOrReleaseItsLease() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let box = ClozeOfflineOutbox(api: client(), root: root)
        try box.activate(userID: 1)
        let playback = pending()
        try box.update { $0.playbacks = [playback] }
        XCTAssertThrowsError(try box.update { $0.playbacks.append(playback) })
        let changed = ClozePendingPlayback(targetID: "other", leaseID: playback.leaseID, attemptID: playback.attemptID, event: playback.event)
        XCTAssertThrowsError(try box.update { $0.playbacks = [changed] })
        XCTAssertTrue(ClozeLocalRetention.referencedLeases(box.state).contains("lease"))
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!, Data())
        }
        try await box.flush { _ in XCTFail("Rejected playback cannot be acknowledged") }
        XCTAssertNotNil(box.state.playbacks.first?.rejection)
        try box.activate(userID: 2)
        XCTAssertTrue(box.state.playbacks.isEmpty)
        try box.activate(userID: 1)
        XCTAssertNotNil(box.state.playbacks.first?.rejection)
        try box.retryRejected(attemptID: "attempt")
        XCTAssertNil(box.state.playbacks.first?.rejection)
    }

    @MainActor
    func testAccountSwitchDuringPlaybackAcknowledgementKeepsOriginalReceipt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let box = ClozeOfflineOutbox(api: client(), root: root)
        try box.activate(userID: 1)
        try box.update { $0.playbacks = [pending()] }
        MockURLProtocol.handler = { request in
            let data = Data("{\"outcome\":{\"activityId\":\"playback\",\"attemptId\":\"attempt\",\"status\":\"recorded\",\"invalidatedReviewIds\":[]}}".utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        do {
            try await box.flush { _ in try box.activate(userID: 2) }
            XCTFail("Expected account cancellation")
        } catch is CancellationError {}
        XCTAssertTrue(box.state.playbacks.isEmpty)
        try box.activate(userID: 1)
        XCTAssertEqual(box.state.playbacks.first?.id, "playback")
    }

    @MainActor
    private func pending() -> ClozePendingPlayback {
        .init(targetID: "target", leaseID: "lease", attemptID: "attempt",
              event: .init(id: "playback", surface: .answer, playedAt: ISO8601Milliseconds.canonicalDate(.now)))
    }

    @MainActor
    private func client() -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
    }

    @MainActor
    private func fixture() throws -> ClozePreparedLease {
        let at = ISO8601Milliseconds.canonicalDate(.now)
        let card = StudyCard(id: "card", noteId: nil, cardType: "cloze", prompt: .null, answer: .null,
            state: .init(dueAt: at, introducedAt: at.addingTimeInterval(-86400), failedAt: nil, queueState: "review", scheduler: nil, source: .null),
            answerAudioSource: nil, createdAt: at, updatedAt: at)
        let evidence = try StorageCodec.decoder.decode(JSONValue.self, from: StorageCodec.encoder.encode(ClozeProductionRun()))
        let target = ClozeTarget(id: "target", label: "延期", sense: "postpone", timeZone: "UTC", policy: .null,
            policyVersion: 1, evidence: .object(["productionRun": evidence]),
            cards: [.init(id: "card", kind: "production", dueAt: at, role: "production", policyReason: nil, availableAt: at)])
        let context = ClozePreparedSnapshot.Context(id: "context", revision: 1, evidenceVersion: 1,
            bundle: .init(prompt: .object(["clozeText": .string("雨で{{c1::延期した}}。")]),
                answer: .object(["answerAudio": .object(["url": .string("https://example.test/context.mp3")])])) )
        return .init(id: "lease", issuedAt: at, expiresAt: at.addingTimeInterval(86400),
            snapshot: .init(version: 1, target: target, productionCardId: "card",
                rotation: .init(cycle: 1, remainingContextIds: ["context"], lastContextId: nil),
                cards: [.init(id: "card", card: card, schedule: .null, contentRevision: 1)], contexts: [context], exposures: []))
    }
}
