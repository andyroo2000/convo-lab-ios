import XCTest
@testable import ConvoLab

final class ClozeGradeProjectionTests: XCTestCase {
    @MainActor
    func testDiversityCapChangesDueOnlyAndSingleContextKeepsNormalSchedule() throws {
        let card = matureCard()
        let event = grade(context: "a")
        let normal = try card.applyingReview(.easy, at: event.reviewedAt!)
        let capped = try ClozeGradeProjection.apply(card: card, event: event, run: .init(),
            production: true, usableContexts: 2, sameDayRelearning: false)
        XCTAssertTrue(capped.capped)
        XCTAssertEqual(capped.card.state.dueAt, event.reviewedAt!.addingTimeInterval(7 * 86400))
        XCTAssertEqual(capped.card.state.scheduler?["scheduled_days"], .number(7))
        for key in ["stability", "difficulty", "reps", "lapses", "state", "last_review"] {
            XCTAssertEqual(capped.card.state.scheduler?[key], normal.state.scheduler?[key])
        }
        let single = try ClozeGradeProjection.apply(card: card, event: event, run: .init(),
            production: true, usableContexts: 1, sameDayRelearning: false)
        XCTAssertFalse(single.capped)
        XCTAssertEqual(single.card.state, normal.state)
    }

    @MainActor
    func testSecondIndependentContextLiftsCapAndSameDayRepeatDoesNot() throws {
        let event = grade(context: "b")
        var run = ClozeProductionRun()
        run.accept(grade(context: "a", offset: -86400), sameDayRelearning: false)
        let result = try ClozeGradeProjection.apply(card: matureCard(), event: event, run: run,
            production: true, usableContexts: 2, sameDayRelearning: false)
        XCTAssertTrue(result.productionRun.diverse)
        XCTAssertFalse(result.capped)
        let repeatResult = try ClozeGradeProjection.apply(card: matureCard(), event: event, run: run,
            production: true, usableContexts: 2, sameDayRelearning: true)
        XCTAssertFalse(repeatResult.productionRun.diverse)
        XCTAssertTrue(repeatResult.capped)
        var lapse = event
        lapse.rating = "again"
        var afterLapse = result.productionRun
        afterLapse.accept(lapse, sameDayRelearning: true)
        XCTAssertEqual(afterLapse, ClozeProductionRun())
    }

    @MainActor
    private func grade(context: String, offset: TimeInterval = 0) -> ClozeOfflineEvent {
        let date = Date(timeIntervalSince1970: 1796644800 + offset)
        return .init(id: "receipt", attemptId: "attempt", cardId: "card", contextId: context, contextRevision: 1,
            kind: .review, shownAt: date, revealedAt: date, reviewedAt: date, rating: "easy", timeZone: "UTC")
    }

    @MainActor
    private func matureCard() -> StudyCard {
        let date = Date(timeIntervalSince1970: 1796644800)
        let scheduler: JSONValue = .object([
            "due": .string(ISO8601Milliseconds.string(from: date)), "stability": .number(100),
            "difficulty": .number(5), "elapsed_days": .number(90), "scheduled_days": .number(90),
            "reps": .number(8), "lapses": .number(0), "state": .number(2), "learning_steps": .number(0),
            "last_review": .string(ISO8601Milliseconds.string(from: date.addingTimeInterval(-90 * 86400)))
        ])
        return StudyCard(id: "card", noteId: nil, cardType: "cloze", prompt: .null, answer: .null,
            state: .init(dueAt: date, introducedAt: date.addingTimeInterval(-100 * 86400), failedAt: nil,
                         queueState: "review", scheduler: scheduler, source: .null), answerAudioSource: nil,
            clozeTargetId: "target", createdAt: date, updatedAt: date)
    }
}
