import XCTest
@testable import ConvoLab

final class ClozeOfflineQueueTests: XCTestCase {
    @MainActor
    func testPreparingCachedFamilyDoesNotDisplayOrAdvanceAnything() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try await fixture.store.prepareClozeReserve([fixture.card], userID: 1,
            generation: fixture.store.accountActivationGeneration, preparesMedia: false)
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.pending.isEmpty)
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.prompts.isEmpty)
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.playbacks.isEmpty)
        XCTAssertEqual(try fixture.store.clozeStudy.outbox.lease("lease").snapshot.rotation.remainingContextIds, ["a", "b"])
    }

    @MainActor
    func testLocalRelearningOnlyReturnsWhenProjectedDueDateArrives() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let session = ClozeReviewSession()
        await session.begin(card: fixture.card, practice: false, store: fixture.store)
        try session.reveal(store: fixture.store)
        let grade = try session.grade(.again, store: fixture.store)
        let due = try XCTUnwrap(grade.after.state.dueAt)
        fixture.store.activateOfflineDueCards(at: due.addingTimeInterval(-1))
        XCTAssertTrue(fixture.store.cards.isEmpty)
        fixture.store.activateOfflineDueCards(at: due.addingTimeInterval(1))
        XCTAssertEqual(fixture.store.cards.map(\.reviewCardID), [fixture.card.reviewCardID])
        XCTAssertEqual(fixture.store.cards.first?.state.dueAt, due)
    }

    @MainActor
    func testSiblingExposureDelaysEligibilityWithoutMovingScheduledDate() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var progress = try ClozeLocalProgress(lease: fixture.lease)
        let until = Date.now.addingTimeInterval(24 * 3600)
        progress.exposures["sibling"] = .init(cardId: "sibling", exposedAt: .now, separationUntil: until, previewSeparationUntil: nil)
        XCTAssertEqual(ClozeOfflineAvailability.nextDate(cardID: "card", lease: fixture.lease, progress: progress), until)
        XCTAssertEqual(progress.cards["card"]?.state.dueAt, fixture.card.state.dueAt)
        progress.requiresRefresh = true
        XCTAssertNil(ClozeOfflineAvailability.nextDate(cardID: "card", lease: fixture.lease, progress: progress))
    }

    @MainActor
    func testExpiredBundleAndUnknownTargetsAreNotOfflineReady() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let expired = ClozeOfflineQueueSnapshot(cards: [fixture.card], outbox: fixture.store.clozeStudy.outbox,
            at: fixture.lease.expiresAt.addingTimeInterval(1))
        XCTAssertFalse(expired.isReady(fixture.card))
        XCTAssertFalse(expired.isPrepared(fixture.card))
        XCTAssertNil(expired.availableAt(fixture.card))
        fixture.store.clozeStudy.deactivate()
        XCTAssertTrue(fixture.store.clozeSessionCards([fixture.card]).isEmpty)
        XCTAssertEqual(fixture.store.clozeSessionCards([fixture.card], allowsPreparation: true).count, 1)
    }

    @MainActor
    func testProductionWinsDueTieAndOnlyOneSiblingEntersQueue() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let sibling = fixture.card.replacingIdentity(id: "aaa", syncId: "aaa")
        let snapshot = ClozeOfflineQueueSnapshot(cards: [sibling, fixture.card], outbox: fixture.store.clozeStudy.outbox, at: .now)
        XCTAssertEqual(snapshot.ordered([sibling, fixture.card]).map(\.id), ["card", "aaa"])
        XCTAssertEqual(fixture.store.clozeSessionCards(snapshot.ordered([sibling, fixture.card])).map(\.id), ["card"])
    }

    @MainActor
    func testFrozenPromptCanReactivateAfterBundleExpiry() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let prompt = try await fixture.store.beginClozeReview(card: fixture.card, practice: false)
        fixture.store.cards = []
        let record = try XCTUnwrap(fixture.store.localCardRepository.record(matching: fixture.card, userID: 1))
        record.isInActiveSession = false
        try fixture.container.mainContext.save()
        fixture.store.activateOfflineDueCards(at: fixture.lease.expiresAt.addingTimeInterval(1))
        XCTAssertEqual(fixture.store.cards.map(\.id), ["card"])
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.prompts["target"]?.event, prompt.event)
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.pending.count, 1)
    }

}
