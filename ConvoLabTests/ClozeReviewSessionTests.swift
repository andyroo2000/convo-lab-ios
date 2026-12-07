import XCTest
@testable import ConvoLab

final class ClozeReviewSessionTests: XCTestCase {
    @MainActor
    func testFrozenReviewUsesDedicatedDurableOutboxAndOneCompletion() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let store = fixture.store
        let session = ClozeReviewSession()
        await session.begin(card: fixture.card, practice: false, store: store)
        XCTAssertNil(session.error)
        XCTAssertEqual(session.prompt?.card.prompt["clozeText"]?.stringValue, "雨で{{c1::延期した}}。")
        XCTAssertEqual(store.clozeStudy.outbox.state.pending.count, 1)
        try session.reveal(store: store)
        XCTAssertTrue(session.revealed)
        let result = try session.grade(.good, store: store)
        XCTAssertFalse(result.practice)
        XCTAssertTrue(session.completed)
        XCTAssertEqual(store.clozeStudy.outbox.state.pending.count, 3)
        XCTAssertEqual(try store.reviewOutbox.pendingDeliverableCount(), 0)
        XCTAssertEqual(store.sessionCompletedCardIDs, [fixture.card.id])
        XCTAssertEqual(store.clozeSessionGrades[result.event.attemptId], fixture.card.id)
        XCTAssertTrue(store.cards.isEmpty)
        XCTAssertEqual(store.libraryCards.first?.state, result.after.state)
        XCTAssertEqual(store.libraryCards.first?.prompt, fixture.card.prompt)
        XCTAssertThrowsError(try session.grade(.easy, store: store))
    }

    @MainActor
    func testPracticeNeverCountsCompletionOrChangesSchedule() async throws {
        let fixture = try ClozeReviewFixture(practiceOnly: true)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let session = ClozeReviewSession()
        await session.begin(card: fixture.card, practice: true, store: fixture.store)
        try session.reveal(store: fixture.store)
        let grade = try session.grade(.easy, store: fixture.store)
        XCTAssertTrue(grade.practice)
        XCTAssertEqual(grade.before.state, grade.after.state)
        XCTAssertTrue(fixture.store.sessionCompletedCardIDs.isEmpty)
        XCTAssertTrue(fixture.store.clozeSessionGrades.isEmpty)
    }

    @MainActor
    func testReopeningRestoresFrozenRevealAndClosingRetainsReceipts() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let first = ClozeReviewSession()
        await first.begin(card: fixture.card, practice: false, store: fixture.store)
        try first.reveal(store: fixture.store)
        let frozen = first.prompt
        first.stop()
        let reopened = ClozeReviewSession()
        await reopened.begin(card: fixture.card, practice: false, store: fixture.store)
        XCTAssertEqual(reopened.prompt?.event, frozen?.event)
        XCTAssertTrue(reopened.revealed)
        try reopened.close(store: fixture.store)
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.pending.count, 2)
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.prompts.isEmpty)
        XCTAssertTrue(fixture.store.sessionCompletedCardIDs.isEmpty)
    }

    @MainActor
    func testOldScreenCannotRevealOrGradeAfterAccountChanges() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let session = ClozeReviewSession()
        await session.begin(card: fixture.card, practice: false, store: fixture.store)
        fixture.store.activate(userID: 2)
        XCTAssertThrowsError(try session.reveal(store: fixture.store))
        XCTAssertThrowsError(try session.grade(.good, store: fixture.store))
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.pending.isEmpty)
        fixture.store.activate(userID: 1)
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.pending.count, 1)
    }

    @MainActor
    func testOrdinaryReviewPathRefusesRotatingCards() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let result = await fixture.store.recordReviewResult(card: fixture.card, rating: .good, duration: .seconds(1))
        XCTAssertNil(result)
        XCTAssertEqual(try fixture.store.reviewOutbox.pendingDeliverableCount(), 0)
        XCTAssertTrue(fixture.store.sessionCompletedCardIDs.isEmpty)
    }

    @MainActor
    func testOnlyScheduleChangingAcknowledgementsRequireCanonicalPull() {
        for status in ["started", "revealed", "preview", "recorded"] {
            XCTAssertFalse(StudyStore.clozeOutcomeChangesSchedule(.init(attemptId: "attempt", status: status, reason: nil, invalidatedReviewIds: [])))
        }
        for status in ["graded", "practice"] {
            XCTAssertTrue(StudyStore.clozeOutcomeChangesSchedule(.init(attemptId: "attempt", status: status, reason: nil, invalidatedReviewIds: [])))
        }
        XCTAssertTrue(StudyStore.clozeOutcomeChangesSchedule(.init(attemptId: "attempt", status: "started", reason: nil, invalidatedReviewIds: ["older"])))
    }

}
