import XCTest
@testable import ConvoLab

final class ClozeInitialLearningTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    @MainActor
    func testServerDemotionOfALessonRequiresCanonicalProjectionRefresh() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let api = APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
        let fixture = try ClozeReviewFixture(client: api)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let lease = try prepare(fixture)
        let box = fixture.store.clozeStudy.outbox
        let prompt = try box.beginLesson(targetID: "target", cardID: "card")
        _ = try box.reveal(targetID: "target")
        let grade = try box.grade(targetID: "target", rating: .easy)
        XCTAssertFalse(grade.practice)
        XCTAssertEqual(box.state.progress[lease.id]?.productionRun.dayCount, 0)
        XCTAssertLessThanOrEqual(try XCTUnwrap(grade.after.state.dueAt), try XCTUnwrap(grade.event.reviewedAt).addingTimeInterval(7 * 86400))
        let attemptID = prompt.event.attemptId
        MockURLProtocol.handler = { request in
            let body = "{\"outcome\":{\"attemptId\":\"\(attemptID)\",\"status\":\"practice\",\"reason\":\"lesson_requires_new_card\",\"invalidatedReviewIds\":[]}}"
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        try await box.flush { _ in }
        XCTAssertTrue(box.state.pending.isEmpty)
        XCTAssertEqual(box.state.progress[lease.id]?.requiresRefresh, true)
        XCTAssertEqual(box.state.outcomes[attemptID]?.status, "practice")
    }

    @MainActor
    func testTeachingReopensTheSameContextAndSchedulesOnceWithoutEvidence() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let lease = try prepare(fixture)
        let box = fixture.store.clozeStudy.outbox
        let prompt = try box.beginLesson(targetID: "target", cardID: "card")
        XCTAssertEqual(prompt.event.kind, .lesson)
        let revealed = try box.reveal(targetID: "target")
        box.deactivate()
        try box.activate(userID: 1)
        let resumed = try box.beginLesson(targetID: "target", cardID: "card")
        XCTAssertEqual(resumed.event, revealed.event)
        XCTAssertEqual(resumed.card.prompt, prompt.card.prompt)
        XCTAssertThrowsError(try box.begin(targetID: "target", cardID: "card"))
        let result = try box.grade(targetID: "target", rating: .good)
        XCTAssertFalse(result.practice)
        XCTAssertNotNil(result.after.state.introducedAt)
        XCTAssertNotEqual(result.after.state.queueState, "new")
        XCTAssertEqual(result.event.kind, .lesson)
        XCTAssertEqual(box.state.progress[lease.id]?.productionRun, ClozeProductionRun())
        XCTAssertEqual(box.state.progress[lease.id]?.rotation.remainingContextIds, ["b"])
        XCTAssertEqual(box.state.pending.map { $0.event.kind }, [.lesson, .lesson, .lesson])
        XCTAssertEqual(Set(box.state.pending.map { $0.event.attemptId }), [prompt.event.attemptId])
        XCTAssertThrowsError(try box.grade(targetID: "target", rating: .good))
        let due = try XCTUnwrap(result.after.state.dueAt)
        XCTAssertThrowsError(try box.beginLesson(targetID: "target", cardID: "card", at: due))
    }

    @MainActor
    func testLessonRequiresReservationAndCannotReplaceAMatureReview() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let box = fixture.store.clozeStudy.outbox
        XCTAssertThrowsError(try box.beginLesson(targetID: "target", cardID: "card"))
        _ = try prepare(fixture, reserved: false)
        XCTAssertThrowsError(try box.beginLesson(targetID: "target", cardID: "card"))
        XCTAssertTrue(box.state.pending.isEmpty)
        XCTAssertTrue(box.state.prompts.isEmpty)
    }

    @MainActor
    func testSeparatePreviewStillDemotesAnInitialQuizToPractice() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let lease = try prepare(fixture)
        let box = fixture.store.clozeStudy.outbox
        let at = ISO8601Milliseconds.canonicalDate(.now)
        let prompt = try box.beginLesson(targetID: "target", cardID: "card", at: at)
        let preview = ClozeOfflineEvent(id: "preview", attemptId: "preview", cardId: "card", contextId: "a",
            contextRevision: 1, kind: .preview, shownAt: at.addingTimeInterval(1), timeZone: lease.snapshot.target.timeZone)
        try box.update { $0.progress[lease.id]?.expose(preview, at: preview.shownAt, target: lease.snapshot.target) }
        _ = try box.reveal(targetID: "target", at: at.addingTimeInterval(2))
        let result = try box.grade(targetID: "target", rating: .easy, at: at.addingTimeInterval(3))
        XCTAssertTrue(result.practice)
        XCTAssertEqual(result.after.state, prompt.card.state)
        XCTAssertEqual(result.event.kind, .lesson)
        XCTAssertEqual(box.state.progress[lease.id]?.rotation.remainingContextIds, ["a", "b"])
    }

    @MainActor
    private func prepare(_ fixture: ClozeReviewFixture, reserved: Bool = true) throws -> ClozePreparedLease {
        let before = fixture.card
        let card = StudyCard(id: before.id, noteId: before.noteId, cardType: before.cardType,
            prompt: before.prompt, answer: before.answer,
            state: .init(dueAt: nil, introducedAt: nil, failedAt: nil, queueState: "new", scheduler: nil, source: .null),
            answerAudioSource: nil, clozeTargetId: before.clozeTargetId,
            requiredReviewCapability: before.requiredReviewCapability, createdAt: before.createdAt, updatedAt: before.updatedAt)
        var snapshot = fixture.lease.snapshot
        snapshot.cards[0].card = card
        let lease = ClozePreparedLease(id: "lesson-lease", issuedAt: fixture.lease.issuedAt,
            expiresAt: fixture.lease.expiresAt, snapshot: snapshot)
        let box = fixture.store.clozeStudy.outbox
        try box.cache(lease)
        try box.update {
            var progress = try ClozeLocalProgress(lease: lease)
            if reserved { progress.introductions["card"] = lease.issuedAt }
            $0.progress[lease.id] = progress
        }
        return lease
    }
}
