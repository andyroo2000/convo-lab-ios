import XCTest
@testable import ConvoLab

final class ClozePolicyProjectionTests: XCTestCase {
    @MainActor
    func testProductionUnlockPersistsButStillWaitsForSiblingSeparation() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let lease = try configured(fixture.lease)
        let outbox = fixture.store.clozeStudy.outbox
        try outbox.cache(lease)
        try outbox.update { $0.progress[lease.id] = try ClozeLocalProgress(lease: lease) }
        try outbox.update { $0.progress[lease.id]?.introductions["audio"] = lease.issuedAt }
        XCTAssertNil(ClozeOfflineAvailability.nextDate(cardID: "audio", lease: lease, progress: try XCTUnwrap(outbox.state.progress[lease.id])))
        let shown = Date.now
        _ = try outbox.begin(targetID: "target", cardID: "card", at: shown)
        _ = try outbox.reveal(targetID: "target", at: shown.addingTimeInterval(1))
        _ = try outbox.grade(targetID: "target", rating: .hard, at: shown.addingTimeInterval(2))
        let progress = try XCTUnwrap(outbox.state.progress[lease.id])
        XCTAssertTrue(try XCTUnwrap(progress.policy).productionSuccess)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(ClozeOfflineAvailability.nextDate(cardID: "audio", lease: lease, progress: progress)), shown.addingTimeInterval(86400))
        XCTAssertThrowsError(try outbox.begin(targetID: "target", cardID: "audio", at: shown.addingTimeInterval(3)))
        outbox.deactivate()
        try outbox.activate(userID: 1)
        XCTAssertTrue(try XCTUnwrap(outbox.state.progress[lease.id]?.policy).productionSuccess)
    }

    @MainActor
    func testPolicySuccessCannotBypassManualOrSourceRestriction() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var lease = try configured(fixture.lease)
        lease.snapshot.cards[1].availableWithoutPolicyAt = nil
        var progress = try ClozeLocalProgress(lease: lease)
        progress.policy?.productionSuccess = true
        progress.introductions["audio"] = lease.issuedAt
        XCTAssertNil(ClozePolicyProjection.availableAt(cardID: "audio", lease: lease, progress: progress))
    }

    @MainActor
    func testRetirementIsEarnedAcrossDaysAndSurvivesLapse() throws {
        let at = Date.now
        var policy = ClozePolicyProgress(productionSuccess: false, meaningRetirementEarned: false,
            audioRetirementEarned: false, activatedAt: at.addingTimeInterval(-86400), recognitionRun: .init(), audioRun: .init())
        policy.audioRun.dayCount = 3
        policy.audioRun.hasListeningGap = true
        policy.audioRun.lastReviewedAt = at.addingTimeInterval(-100)
        var run = ClozeProductionRun(dayCount: 3, contextIds: ["a", "b"], firstReviewedAt: at.addingTimeInterval(-8 * 86400),
            lastReviewedAt: at, lastStudyDay: "2026-12-07")
        policy.accept(event(at: at, rating: "good"), role: "production", productionRun: run,
            usableContexts: 2, sameDayRelearning: false, previousExposure: nil)
        XCTAssertTrue(policy.meaningRetirementEarned)
        XCTAssertTrue(policy.audioRetirementEarned)
        run = .init()
        policy.accept(event(at: at.addingTimeInterval(86400), rating: "again"), role: "production", productionRun: run,
            usableContexts: 2, sameDayRelearning: false, previousExposure: nil)
        XCTAssertTrue(policy.meaningRetirementEarned)
        XCTAssertTrue(policy.audioRetirementEarned)
        XCTAssertTrue(policy.productionSuccess)
    }

    @MainActor
    func testRecognitionContinuationExcludesLessonsAndSameDayGapAndPreservesSuccessAfterLapse() {
        let at = Date.now
        var run = ClozeRecognitionRun()
        run.accept(event(at: at, rating: "good", kind: .lesson), sameDayRelearning: false, previousExposure: nil)
        XCTAssertFalse(run.hasSuccess)
        run.accept(event(at: at, rating: "hard"), sameDayRelearning: false, previousExposure: nil)
        run.accept(event(at: at.addingTimeInterval(1), rating: "easy"), sameDayRelearning: false, previousExposure: at.addingTimeInterval(-8 * 86400))
        XCTAssertEqual(run.dayCount, 1)
        XCTAssertFalse(run.hasListeningGap)
        run.accept(event(at: at.addingTimeInterval(2), rating: "again"), sameDayRelearning: true, previousExposure: nil)
        XCTAssertTrue(run.hasSuccess)
        XCTAssertEqual(run.dayCount, 0)
    }

    @MainActor
    func testLessonActivatesProductionWithoutRetrievalEvidenceAndLegacyLeaseStaysConservative() async throws {
        let at = Date.now
        var state = ClozePolicyProgress(productionSuccess: false, meaningRetirementEarned: false,
            audioRetirementEarned: false, activatedAt: nil, recognitionRun: .init(), audioRun: .init())
        state.accept(event(at: at, rating: "easy", kind: .lesson), role: "production", productionRun: .init(),
            usableContexts: 2, sameDayRelearning: false, previousExposure: nil)
        XCTAssertEqual(state.activatedAt, at)
        XCTAssertFalse(state.productionSuccess)
        XCTAssertFalse(state.meaningRetirementEarned)
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let progress = try ClozeLocalProgress(lease: fixture.lease)
        XCTAssertNil(progress.policy)
        XCTAssertEqual(ClozePolicyProjection.availableAt(cardID: "card", lease: fixture.lease, progress: progress),
            fixture.lease.snapshot.target.cards.first?.availableAt)
    }

    @MainActor
    private func event(at: Date, rating: String, kind: ClozeOfflineEvent.Kind = .review) -> ClozeOfflineEvent {
        .init(id: "event", attemptId: "attempt", cardId: "card", contextId: "a", contextRevision: 1,
            kind: kind, shownAt: at, revealedAt: at, reviewedAt: at, rating: rating, timeZone: "UTC")
    }

    @MainActor
    private func configured(_ original: ClozePreparedLease) throws -> ClozePreparedLease {
        let at = original.issuedAt
        let audio = StudyCard(id: "audio", noteId: nil, cardType: "audio", prompt: .object([:]), answer: .object([:]),
            state: .init(dueAt: at, introducedAt: nil, failedAt: nil, queueState: "new", scheduler: nil, source: .null),
            answerAudioSource: nil, clozeTargetId: "target", requiredReviewCapability: "rotating_cloze_offline_v1", createdAt: at, updatedAt: at)
        let run = try StorageCodec.decoder.decode(JSONValue.self, from: StorageCodec.encoder.encode(ClozeRecognitionRun()))
        let originalTarget = original.snapshot.target
        let evidence = originalTarget.evidence.replacingObjectValues(["audioRun": run, "recognitionRun": run])
        let target = ClozeTarget(id: originalTarget.id, label: originalTarget.label, sense: originalTarget.sense,
            timeZone: originalTarget.timeZone, policy: .object(["roles": .object(["audio": .string("audio")])]),
            policyVersion: 1, evidence: evidence, cards: originalTarget.cards + [
                .init(id: "audio", kind: "recognition", dueAt: at, role: "audio", policyReason: "production_first", availableAt: nil)])
        var cards = original.snapshot.cards
        cards[0].availableWithoutPolicyAt = at
        cards.append(.init(id: "audio", card: audio, schedule: .object([:]), contentRevision: 1, availableWithoutPolicyAt: at))
        return .init(id: "projection-lease", issuedAt: at, expiresAt: original.expiresAt,
            snapshot: .init(version: 1, target: target, productionCardId: "card", rotation: original.snapshot.rotation,
                cards: cards, contexts: original.snapshot.contexts, exposures: [],
                policyProjection: .init(version: 1, productionActive: true, activatedAt: nil)))
    }
}
