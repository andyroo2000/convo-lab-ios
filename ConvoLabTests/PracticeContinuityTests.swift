import XCTest
import UIKit
@testable import ConvoLab

final class PracticeContinuityTests: XCTestCase {
    private func point(_ index: Int, version: Int = 2, busy: Bool = false,
                       phase: String = "explanation", revision: Int = 0,
                       topics: [String] = ["first", "second", "third"], error: String? = nil) -> PracticeSession {
        let waiting = busy || error != nil
        let lesson = PracticeFixtureContent.lesson(for: "polite")
        let state = PracticeState(phase: phase, topics: [], topicsReady: true, topicIds: topics, topicIndex: index,
                                  lesson: waiting ? nil : lesson, turns: phase == "exercise" ? [PracticeFixtureContent.question] : [])
        return PracticeSession(id: "s", entryId: "e", analysisId: "a", replyRevision: revision, version: version,
                               busy: busy, error: error, pendingText: nil, state: state)
    }

    func testPollingAndRetryArchiveEachPointOnceWithoutChangingGradedTurns() {
        let exercise = point(0, phase: "exercise")
        let busy = point(1, version: 3, busy: true)
        let failed = point(1, version: 4, error: "Try again")
        let ready = point(1, version: 5)
        var history = PracticeHistory()
        history.record(from: exercise, to: busy)
        history.record(from: busy, to: failed)
        history.record(from: failed, to: ready)
        history.record(from: ready, to: exercise)
        XCTAssertEqual(history.points.map(\.topicIndex), [0])
        XCTAssertEqual(history.points.first?.turns.first?.id, "question")
        XCTAssertTrue(ready.state.turns.isEmpty)
        history.record(from: ready, to: point(2, version: 6))
        XCTAssertEqual(history.points.map(\.topicIndex), [0, 1])
    }

    func testHistoryDoesNotCrossResetsOrSelectionChanges() {
        for reset in [point(0), point(1, phase: "topics"), point(1, phase: "complete"),
                      point(1, revision: 1), point(1, topics: ["third", "second", "first"])] {
            var history = PracticeHistory()
            history.record(from: point(0), to: point(1))
            XCTAssertEqual(history.points.count, 1)
            history.record(from: point(1), to: reset)
            XCTAssertTrue(history.points.isEmpty)
        }
    }

    func testNextPointUsesSeparateTypingBeatsAndHoldsForLateTeaching() {
        let busy = point(1, busy: true)
        let ready = point(1)
        let start = PracticeIntroduction.settled.receiving(from: point(0), to: busy, continuing: true)
        XCTAssertEqual(start, .bridgeTyping)
        XCTAssertFalse(start.showsNotes)
        XCTAssertEqual(start.next?.delay, .milliseconds(1400))
        XCTAssertEqual(start.receiving(from: busy, to: ready, continuing: true), start)
        XCTAssertEqual(start.next?.stage.next?.stage.next?.stage, .notesTyping)
        XCTAssertEqual(PracticeIntroduction.notesTyping.next?.delay, .milliseconds(1750))
        let wait = PracticeIntroduction.waiting
        XCTAssertNil(wait.next)
        XCTAssertTrue(wait.typingNotes)
        XCTAssertFalse(wait.showsPrompt)
        XCTAssertEqual(wait.receiving(from: busy, to: busy, continuing: true), wait)
        let notes = wait.receiving(from: busy, to: ready, continuing: true)
        XCTAssertEqual(notes, .notesRevealing)
        XCTAssertEqual(notes.next?.stage.next?.stage, .typing)
        XCTAssertEqual(wait.receiving(from: busy, to: point(1, error: "Retry"), continuing: true), .settled)
        XCTAssertEqual(PracticeIntroduction.settled.receiving(from: ready, to: ready, continuing: true), .settled)
    }

    func testMotionIsLimitedToTheArrivingMessage() {
        XCTAssertEqual(PracticeIntroduction.bridgeTyping.bridgeMotion, .typing)
        XCTAssertEqual(PracticeIntroduction.bridgeRevealing.bridgeMotion, .pop)
        XCTAssertEqual(PracticeIntroduction.bridgeRevealing.next?.delay, .milliseconds(400))
        XCTAssertEqual(PracticeIntroduction.notesTyping.bridgeMotion, .still)
        XCTAssertEqual(PracticeIntroduction.notesTyping.notesMotion, .typing)
        XCTAssertEqual(PracticeIntroduction.waiting.notesMotion, .typing)
        XCTAssertEqual(PracticeIntroduction.notesRevealing.notesMotion, .pop)
        XCTAssertEqual(PracticeIntroduction.notesRevealing.next?.delay, .milliseconds(400))
        XCTAssertEqual(PracticeIntroduction.typing.notesMotion, .still)
        XCTAssertEqual(PracticeIntroduction.typing.promptMotion, .typing)
        XCTAssertEqual(PracticeIntroduction.revealing.promptMotion, .pop)
        XCTAssertEqual(PracticeIntroduction.settled.promptMotion, .still)
    }

    func testRetryWaitsForNotesWithoutPlayingBridgeAgain() {
        let failed = point(1, error: "Retry")
        let retry = point(1, busy: true)
        let ready = point(1)
        let waiting = PracticeIntroduction.settled.receiving(from: failed, to: retry, continuing: true)
        XCTAssertEqual(waiting, .waiting)
        XCTAssertEqual(waiting.receiving(from: retry, to: ready, continuing: true), .notesRevealing)
        XCTAssertEqual(PracticeIntroduction.settled.receiving(from: failed, to: ready, continuing: true), .notesRevealing)
        let resumed = waiting.receiving(from: retry, to: point(1, phase: "exercise"), continuing: true)
        XCTAssertEqual(resumed, .settled)
    }

    @MainActor
    func testTutorExampleAndMessageUseSameSizeWithEnglishSerifAndSelectedJapanese() throws {
        for selection in ["klee", "serif", "sans"] {
            let style = JournalTypography(font: selection, size: 23)
            let mixed = PracticeText(text: "Use 映画[えいが]。", knownKanji: []).attributedText(using: style)
            let example = PracticeText(text: "The movie was interesting.", knownKanji: []).attributedText(using: style)
            let english = try XCTUnwrap(mixed.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
            XCTAssertTrue(english.familyName.contains("Crimson"))
            XCTAssertEqual(english.pointSize, style.size)
            XCTAssertEqual(example.attribute(.font, at: 0, effectiveRange: nil) as? UIFont, english)
            XCTAssertEqual(mixed.attribute(.font, at: 4, effectiveRange: nil) as? UIFont, style.unscaledFont)
            XCTAssertEqual(mixed.attribute(.font, at: mixed.length - 1, effectiveRange: nil) as? UIFont, style.unscaledFont)
        }
    }
}
