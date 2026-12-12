import XCTest
@testable import ConvoLab

final class PracticeIntroductionTests: XCTestCase {
    private let confirmation = PracticeTurn(id: "ok", role: "tutor", kind: "correct", text: "正解！", blocks: [], segments: [])

    func testNewTeachingStartsOnceAfterPreparation() {
        let waiting = sample("topics", busy: true)
        let ready = sample("explanation")
        XCTAssertTrue(PracticeIntroduction.starts(from: waiting, to: ready))
        XCTAssertTrue(PracticeIntroduction.starts(from: ready, to: sample("explanation", index: 1)))
        XCTAssertFalse(PracticeIntroduction.starts(from: nil, to: ready))
        XCTAssertFalse(PracticeIntroduction.starts(from: ready, to: ready))
        XCTAssertFalse(PracticeIntroduction.starts(from: waiting, to: sample("explanation", busy: true)))
        XCTAssertFalse(PracticeIntroduction.starts(from: ready, to: sample("exercise")))
    }

    func testTeachingIsVisibleBeforeTypingAndRevealingTheCheckIn() {
        XCTAssertEqual(PracticeIntroduction.reading.next?.stage, .typing)
        XCTAssertEqual(PracticeIntroduction.reading.next?.delay, .milliseconds(450))
        XCTAssertEqual(PracticeIntroduction.typing.next?.stage, .revealing)
        XCTAssertEqual(PracticeIntroduction.typing.next?.delay, .milliseconds(1080))
        XCTAssertEqual(PracticeIntroduction.revealing.next?.stage, .settled)
        XCTAssertEqual(PracticeIntroduction.revealing.next?.delay, .milliseconds(520))
        XCTAssertNil(PracticeIntroduction.settled.next)
    }

    func testAdvanceIsAvailableAfterSuccessOrFeedbackAndFinishOnLastPoint() {
        XCTAssertTrue(sample("exercise", turns: [confirmation]).state.canAdvance)
        XCTAssertTrue(sample("feedback").state.canAdvance)
        XCTAssertFalse(sample("exercise").state.canAdvance)
        XCTAssertFalse(sample("explanation").state.canAdvance)
        XCTAssertFalse(sample("complete", index: 1).state.canAdvance)
        XCTAssertFalse(sample("topics").state.showsLesson)
        let last = sample("exercise", index: 1).state
        XCTAssertFalse(last.hasNextPoint)
        XCTAssertTrue(last.canAdvance)
    }

    func testHeaderUsesSelectedOrderAndFallsBackForMissingTopics() {
        let state = sample("exercise").state
        XCTAssertEqual(state.pointTitle, "Selected second")
        XCTAssertEqual(sample("feedback", index: 1).state.pointTitle, "Word order")
        XCTAssertEqual(sample("exercise", index: 9).state.pointTitle, "Practice")
    }

    func testPreparingAnAdditionalPointIsDistinctFromGradingAnAnswer() {
        XCTAssertEqual(PracticePreparation.waiting(for: sample("topics", busy: true)), .lesson)
        XCTAssertEqual(PracticePreparation.waiting(for: sample("feedback", index: 1, busy: true)), .lesson)
        XCTAssertNil(PracticePreparation.waiting(for: sample("exercise", busy: true, turns: [confirmation])))
        XCTAssertNil(PracticePreparation.waiting(for: sample("explanation")))
    }

    private func sample(_ phase: String, index: Int = 0, busy: Bool = false, turns: [PracticeTurn] = []) -> PracticeSession {
        let lesson = PracticeLesson(teaching: PracticeTeaching(title: "Word order", explanation: "最後の", examples: []),
                                    exercise: PracticeExercise(format: "dialogue", instruction: "Reply", blocks: []))
        let topics = ["first", "second"].map { PracticeTopic(id: $0, title: "Selected " + $0, kind: "grammar", reason: "") }
        let state = PracticeState(phase: phase, topics: topics, topicsReady: true, topicIds: ["second", "fourth"], topicIndex: index,
                                  lesson: busy ? nil : lesson, turns: turns)
        return PracticeSession(id: "practice", entryId: "entry", analysisId: "analysis", replyRevision: 0, version: 1,
                               busy: busy, error: nil, pendingText: nil, state: state)
    }
}
