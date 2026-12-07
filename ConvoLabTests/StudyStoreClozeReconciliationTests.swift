import Foundation
import XCTest
@testable import ConvoLab

extension StudyStoreTests {
    @MainActor
    func testClozeDemotionPullsCanonicalCardBeforeDroppingOptimisticGrade() async throws {
        let calls = LockedCounter()
        let payload = LockedClozeCardPayload()
        let client = makeClient { request in
            let data: Data
            switch request.url!.path {
            case "/api/sync/feed":
                let checkpoint = calls.next()
                data = Data("{\"data\":[{\"checkpoint\":\(checkpoint),\"resource_id\":\"card\",\"operation\":\"update\"}],\"meta\":{\"next_checkpoint\":\(checkpoint),\"has_more\":false}}".utf8)
            case "/api/study/cards/batch": data = payload.data
            case "/api/study/overview":
                data = Data(#"{"dueCount":1,"newCount":0,"reviewCount":1,"newCardsPerDay":0,"newCardsAvailableToday":0}"#.utf8)
            default:
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
                let attempt = try XCTUnwrap(body["attemptId"] as? String)
                data = Data("{\"outcome\":{\"attemptId\":\"\(attempt)\",\"status\":\"practice\",\"reason\":\"primed\",\"invalidatedReviewIds\":[\"\(attempt)\"]}}".utf8)
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, data)
        }
        let fixture = try ClozeReviewFixture(client: client)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let original = try JSONSerialization.jsonObject(with: StorageCodec.encoder.encode(fixture.card))
        payload.set(try JSONSerialization.data(withJSONObject: ["cards": [original]]))
        let session = ClozeReviewSession()
        await session.begin(card: fixture.card, practice: false, store: fixture.store)
        try session.reveal(store: fixture.store)
        let grade = try session.grade(.good, store: fixture.store)
        XCTAssertNotEqual(grade.after.state, fixture.card.state)
        try await fixture.store.flushClozeReviews()
        XCTAssertEqual(fixture.store.libraryCards.first?.state, fixture.card.state)
        XCTAssertEqual(fixture.store.overview?.dueCount, 1)
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.pending.isEmpty)
        XCTAssertTrue(fixture.store.sessionCompletedCardIDs.isEmpty)
        XCTAssertTrue(fixture.store.invalidatedClozeReviewIDs.contains(grade.event.attemptId))
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.progress[fixture.lease.id]?.requiresRefresh, true)
    }

    @MainActor
    func testExplicitRecoveryRestoresCanonicalScheduleAndPreservesBackup() async throws {
        let payload = LockedClozeCardPayload()
        let client = makeClient { request in
            let data = request.url?.path == "/api/study/cards/batch" ? payload.data
                : Data(#"{"dueCount":1,"newCount":0,"reviewCount":1,"newCardsPerDay":0,"newCardsAvailableToday":0}"#.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, data)
        }
        let fixture = try ClozeReviewFixture(client: client)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let original = try JSONSerialization.jsonObject(with: StorageCodec.encoder.encode(fixture.card))
        payload.set(try JSONSerialization.data(withJSONObject: ["cards": [original]]))
        let session = ClozeReviewSession()
        await session.begin(card: fixture.card, practice: false, store: fixture.store)
        try session.reveal(store: fixture.store)
        let grade = try session.grade(.good, store: fixture.store)
        try await fixture.store.recoverClozeReviews()
        XCTAssertEqual(fixture.store.libraryCards.first?.state, fixture.card.state)
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.pending.isEmpty)
        XCTAssertTrue(fixture.store.invalidatedClozeReviewIDs.contains(grade.event.attemptId))
        let directories = try FileManager.default.contentsOfDirectory(at: fixture.root, includingPropertiesForKeys: nil)
        let backup = try XCTUnwrap(directories.first { $0.lastPathComponent != "1" })
        let retained = try StorageCodec.decoder.decode(ClozeLocalSnapshot.self, from: Data(contentsOf: backup.appending(path: "session.json")))
        XCTAssertEqual(retained.pending.count, 3)
    }

}

private final class LockedClozeCardPayload: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = Data()
    var data: Data { lock.withLock { stored } }
    func set(_ data: Data) { lock.withLock { stored = data } }
}
