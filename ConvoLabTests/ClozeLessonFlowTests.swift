import XCTest
@testable import ConvoLab

final class ClozeLessonFlowTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    @MainActor
    func testPassiveLessonSyncPreservesTheSelectedBatch() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let api = APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
        let fixture = try ClozeReviewFixture(client: api)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let store = fixture.store
        XCTAssertTrue(store.beginLessonSessionPresentation(pileID: "quartet"))
        let card = try prepareLesson(fixture)
        let next = StudyCard(id: "next", noteId: nil, cardType: "recognition", prompt: .object([:]), answer: .object([:]),
            state: card.state, answerAudioSource: nil, createdAt: card.createdAt, updatedAt: card.updatedAt)
        store.cards = [card, next]
        let session = ClozeReviewSession()
        await session.begin(card: card, practice: false, store: store, lesson: true, teaching: true)
        let attemptID = try XCTUnwrap(session.prompt?.event.attemptId)
        MockURLProtocol.handler = { request in
            let events = request.url?.lastPathComponent == "events"
            let body = "{\"outcome\":{\"attemptId\":\"\(attemptID)\",\"status\":\"revealed\",\"reason\":null,\"invalidatedReviewIds\":[]}}"
            return (HTTPURLResponse(url: request.url!, statusCode: events ? 200 : 503, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        try await store.flushClozeReviews()
        XCTAssertEqual(store.cards.map(\.id), ["card", "next"])
        XCTAssertEqual(store.clozeStudy.outbox.state.prompts["target"]?.event.attemptId, attemptID)
        XCTAssertTrue(store.clozeStudy.outbox.state.pending.isEmpty)
    }

    @MainActor
    func testTeachingAndQuizShareOneDurableAttemptButRequireAFreshReveal() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let card = try prepareLesson(fixture)
        let store = fixture.store
        let teaching = ClozeReviewSession()
        await teaching.begin(card: card, practice: false, store: store, lesson: true, teaching: true)
        XCTAssertNil(teaching.error)
        XCTAssertTrue(teaching.revealed)
        let taught = try XCTUnwrap(teaching.prompt)
        XCTAssertEqual(taught.event.kind, .lesson)
        teaching.stop()
        let quiz = ClozeReviewSession()
        await quiz.begin(card: card, practice: false, store: store, lesson: true)
        XCTAssertEqual(quiz.prompt?.event, taught.event)
        XCTAssertEqual(quiz.prompt?.card.prompt, taught.card.prompt)
        XCTAssertFalse(quiz.revealed)
        XCTAssertThrowsError(try quiz.grade(.good, store: store))
        try quiz.reveal(store: store)
        XCTAssertTrue(quiz.revealed)
        XCTAssertEqual(store.clozeStudy.outbox.state.pending.count, 2)
        let graded = try quiz.grade(.good, store: store)
        XCTAssertEqual(quiz.confirmedRating, .good)
        XCTAssertTrue(quiz.completed)
        XCTAssertEqual(quiz.prompt?.event.attemptId, taught.event.attemptId)
        XCTAssertTrue(quiz.revealed, "Keep the rated answer visible during confirmation")
        XCTAssertThrowsError(try quiz.grade(.easy, store: store))
        XCTAssertEqual(quiz.confirmedRating, .good)
        XCTAssertFalse(graded.practice)
        XCTAssertEqual(graded.event.attemptId, taught.event.attemptId)
        XCTAssertNotNil(graded.after.state.introducedAt)
        XCTAssertEqual(store.clozeStudy.outbox.state.progress[taught.leaseID]?.productionRun.dayCount, 0)
        XCTAssertEqual(try store.reviewOutbox.pendingDeliverableCount(), 0)
        XCTAssertEqual(store.clozeStudy.outbox.state.pending.count, 3)
        XCTAssertTrue(store.cards.isEmpty)
    }

    func testScopeEncodingAndCapabilityRoutesMatchTheLessonQueueContract() throws {
        let scope = ClozeLessonScope(pileID: "pile", cohortID: "cohort")
        let input = ClozeIntroductionInput(cardId: "card", scope: scope)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
        XCTAssertEqual(json["scope"] as? [String: String], ["cohortId": "cohort"])
        XCTAssertEqual(json["cardId"] as? String, "card")
        for path in ["/api/study/lessons/start", "/api/study/piles", "/api/study/introduction-cohorts/cohort/lessons/start"] {
            XCTAssertTrue(ClozeReviewCapability.supports(path))
        }
        for path in ["/api/study/introduction-cohorts/lesson-followup", "/api/study/piles/pile", "/api/study/lessons/start/extra"] {
            XCTAssertFalse(ClozeReviewCapability.supports(path))
        }
    }

    @MainActor
    private func prepareLesson(_ fixture: ClozeReviewFixture) throws -> StudyCard {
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
            progress.introductions["card"] = lease.issuedAt
            $0.progress[lease.id] = progress
        }
        fixture.store.cards = [card]
        return card
    }
}
