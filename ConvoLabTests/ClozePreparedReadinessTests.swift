import XCTest
@testable import ConvoLab

final class ClozePreparedReadinessTests: XCTestCase {
    @MainActor
    func testMalformedBundleCannotCountAsPrepared() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var malformed = fixture.lease
        malformed.snapshot.cards = []
        // A different immutable identity represents a malformed server response.
        let lease = ClozePreparedLease(id: "malformed", issuedAt: malformed.issuedAt,
            expiresAt: malformed.expiresAt, snapshot: malformed.snapshot)
        try fixture.store.clozeStudy.outbox.cache(lease)
        XCTAssertThrowsError(try fixture.store.clozeBundleMedia(lease))
        try await fixture.store.prepareClozeReserve([fixture.card], userID: 1,
            generation: fixture.store.accountActivationGeneration, preparesMedia: false)
        XCTAssertNotNil(fixture.store.clozeOfflinePreparationErrors["target"])
        fixture.store.markPrepared(cards: [fixture.card])
        XCTAssertEqual(fixture.store.preparedCardCount, 0)
        let snapshot = ClozeOfflineQueueSnapshot(cards: [fixture.card], outbox: fixture.store.clozeStudy.outbox, at: .now)
        XCTAssertFalse(snapshot.isPrepared(fixture.card))
    }

    @MainActor
    func testPreparedRecordLookupChunksLargeIdentifierSets() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let identifiers = Set((0..<1200).map { "missing-\($0)" }).union([fixture.card.id, fixture.card.reviewCardID])
        let records = try StudyClozePreparedRecords.fetch(context: fixture.container.mainContext, userID: 1, identifiers: identifiers)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.normalizedID, fixture.card.id)
        XCTAssertTrue(try StudyClozePreparedRecords.fetch(context: fixture.container.mainContext, userID: 2, identifiers: identifiers).isEmpty)
    }

    @MainActor
    func testCachedBundlesDoNotSurviveAnAccountChange() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        XCTAssertEqual(try fixture.store.clozeStudy.outbox.lease("lease").id, "lease")
        try fixture.store.clozeStudy.outbox.activate(userID: 2)
        XCTAssertThrowsError(try fixture.store.clozeStudy.outbox.lease("lease"))
        try fixture.store.clozeStudy.outbox.activate(userID: 1)
        XCTAssertEqual(try fixture.store.clozeStudy.outbox.lease("lease").id, "lease")
    }

    @MainActor
    func testPreparedCountAndMediaMarkerFollowBundleInvalidation() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.markPrepared(cards: [fixture.card])
        let record = try XCTUnwrap(fixture.store.localCardRepository.record(matching: fixture.card, userID: 1))
        XCTAssertNotNil(record.mediaPreparedAt)
        XCTAssertEqual(fixture.store.preparedCardCount, 1)
        try fixture.store.clozeStudy.outbox.update {
            var progress = try ClozeLocalProgress(lease: fixture.lease)
            progress.requiresRefresh = true
            $0.progress[fixture.lease.id] = progress
        }
        // Even before a media pass writes SQLite, stale bundles do not count as ready.
        XCTAssertEqual(fixture.store.preparedCardCount, 0)
        fixture.store.markPrepared(cards: [fixture.card])
        XCTAssertNil(record.mediaPreparedAt)
        XCTAssertNil(fixture.store.storageWriteErrorMessage)
    }

    @MainActor
    func testFutureIssuedBundleIsPreparedButCannotBeShownEarly() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let at = fixture.lease.issuedAt.addingTimeInterval(-5)
        let snapshot = ClozeOfflineQueueSnapshot(cards: [fixture.card], outbox: fixture.store.clozeStudy.outbox, at: at)
        XCTAssertTrue(snapshot.isPrepared(fixture.card))
        XCTAssertFalse(snapshot.isReady(fixture.card))
        XCTAssertEqual(snapshot.availableAt(fixture.card), fixture.lease.issuedAt)
    }

    @MainActor
    func testExpiredBundleRequiresOnlinePreparationForNewSession() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let expired = ClozePreparedLease(id: "expired", issuedAt: .now.addingTimeInterval(-3600),
            expiresAt: .now.addingTimeInterval(-1), snapshot: fixture.lease.snapshot)
        try fixture.store.clozeStudy.outbox.cache(expired)
        XCTAssertTrue(fixture.store.clozeSessionCards([fixture.card]).isEmpty)
        // This opt-in is only used for a successfully fetched server queue.
        XCTAssertEqual(fixture.store.clozeSessionCards([fixture.card], allowsPreparation: true).count, 1)
        XCTAssertEqual(fixture.store.preparedCardCount, 0)
    }

    @MainActor
    func testSortingRotatingSiblingsPreservesOrdinaryPositions() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let ordinary = StudyCard(id: "ordinary", noteId: nil, cardType: "basic",
            prompt: fixture.card.prompt, answer: fixture.card.answer, state: fixture.card.state,
            answerAudioSource: nil, createdAt: fixture.card.createdAt, updatedAt: fixture.card.updatedAt)
        let sibling = fixture.card.replacingIdentity(id: "aaa", syncId: "aaa")
        let snapshot = ClozeOfflineQueueSnapshot(cards: [sibling, ordinary, fixture.card],
            outbox: fixture.store.clozeStudy.outbox, at: .now)
        XCTAssertEqual(snapshot.ordered([sibling, ordinary, fixture.card]).map(\.id), ["card", "ordinary", "aaa"])
    }
}
