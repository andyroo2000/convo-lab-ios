import XCTest
@testable import ConvoLab

final class PracticeArrivalTests: XCTestCase {
    private let now = ContinuousClock.now
    private let learner = PracticeTurn(id: "answer", role: "learner", kind: "answer", text: "はい", blocks: [], segments: [])
    private let receipt = PracticeTurn(id: "ok", role: "tutor", kind: "correct", text: "正解！", blocks: [], segments: [], reinforcement: "Great.")
    private let question = PracticeTurn(id: "more", role: "tutor", kind: "question", text: "Tell me more.", blocks: [], segments: [])

    func testOnlyActivePracticeWithMotionAndNoScreenReaderUsesTimedPresentation() {
        XCTAssertTrue(PracticeArrival.enabled(active: true, reduceMotion: false, voiceOver: false))
        XCTAssertFalse(PracticeArrival.enabled(active: false, reduceMotion: false, voiceOver: false))
        XCTAssertFalse(PracticeArrival.enabled(active: true, reduceMotion: true, voiceOver: false))
        XCTAssertFalse(PracticeArrival.enabled(active: true, reduceMotion: false, voiceOver: true))
    }

    @MainActor func testImmediateReadyReplyCanAdvanceWithoutWaitingForARender() async throws {
        let api = APIClient(baseURL: URL(string: "https://journal.test")!)
        let store = JournalStore(api: api, userID: 1, storageRoot: FileManager.default.temporaryDirectory)
        let entry = JournalEntryModel(id: "01arz3ndektsv4rrffq69g5fav", store: store)
        let analysis = JournalAnalysis(id: "01arz3ndektsv4rrffq69g5faw", sourceVersion: 1, status: .ready,
                                       result: nil, error: nil, updatedAt: "")
        let model = PracticeModel(entry: entry, analysis: analysis)
        model.arrival = start("ready")
        model.arrival = model.arrival?.receiving(session([question]))
        let deadline = ContinuousClock.now + .seconds(3)
        while model.arrival?.holding == true && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(model.arrival?.phase, .revealed)
        model.arrival = start("answer")
        model.error = "Please retry."
        XCTAssertNil(model.arrival)
    }

    func testFastGradePopsBeforeTypingThenExpandsTheSameBubble() throws {
        let turns = [learner, receipt, question]
        let rows = PracticeTranscriptRow.rows(for: turns)
        var arrival = try XCTUnwrap(start()?.receiving(session(turns), now: now))
        let first = arrival.presenting(rows)
        XCTAssertEqual(first.map(\.id), ["answer"])
        XCTAssertNil(first[0].reaction)
        let pop = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(pop.instant, now + .milliseconds(320))
        arrival.advance(pop, now: pop.instant)
        XCTAssertTrue(arrival.presenting(rows)[0].popReaction)
        let typing = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(typing.instant, now + .milliseconds(740))
        arrival.advance(typing, now: typing.instant)
        let dots = try XCTUnwrap(arrival.presenting(rows).last)
        XCTAssertTrue(dots.typing)
        XCTAssertNil(dots.note)
        let reveal = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(reveal.instant, now + .milliseconds(1820))
        arrival.advance(reveal, now: reveal.instant)
        let expanded = try XCTUnwrap(arrival.presenting(rows).last)
        XCTAssertEqual(expanded.bubbleID, dots.bubbleID)
        XCTAssertEqual(expanded.note, "That’s right. Great.")
        XCTAssertEqual(expanded.turn.text, question.text)
        XCTAssertTrue(arrival.holding)
        let ready = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(ready.instant, now + .milliseconds(2340))
        arrival.advance(ready)
        XCTAssertFalse(arrival.holding)
    }

    func testSlowReplyUsesActualWaitAndLaterQuestionDoesNotReplayTheNote() throws {
        var arrival = try XCTUnwrap(start()?.receiving(session([], busy: true), now: now))
        XCTAssertEqual(arrival.presenting([]).first?.turn.text, learner.text)
        let typing = try XCTUnwrap(arrival.nextStep)
        arrival.advance(typing, now: typing.instant)
        XCTAssertNil(arrival.nextStep)
        let waiting = [learner, receipt]
        arrival = try XCTUnwrap(arrival.receiving(session(waiting, busy: true), now: now + .seconds(3)))
        let reveal = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(reveal.instant, now + .milliseconds(3420))
        arrival.advance(reveal, now: reveal.instant)
        arrival.advance(try XCTUnwrap(arrival.nextStep))
        let standalone = arrival.presenting(PracticeTranscriptRow.rows(for: waiting))
        let ready = waiting + [question]
        arrival = try XCTUnwrap(arrival.receiving(session(ready), now: now + .seconds(6)))
        let expanded = arrival.presenting(PracticeTranscriptRow.rows(for: ready))
        XCTAssertEqual(expanded.map(\.bubbleID), standalone.map(\.bubbleID))
        XCTAssertEqual(expanded.last?.note, standalone.last?.note)
        XCTAssertEqual(arrival.lateQuestionID, question.id)
        XCTAssertNil(arrival.nextStep)
        let request = PracticeRequest(requestId: "second", expectedVersion: 3, action: "answer", text: "そうです")
        let next = try XCTUnwrap(PracticeArrival(request, after: ready, previous: arrival))
        let displayed = next.presenting(PracticeTranscriptRow.rows(for: ready))
        XCTAssertEqual(displayed.map(\.bubbleID), expanded.map(\.bubbleID) + ["second"])
        XCTAssertFalse(displayed.contains { $0.popReaction })
    }

    @MainActor func testShiftReturnAddsALineBreakWithoutSending() throws {
        let view = JournalWritingTextView()
        let coordinator = JournalDeviceWritingField.Coordinator(text: .constant(""))
        view.delegate = coordinator
        view.chatSend = { XCTFail("A line break must never send the draft.") }
        let command = try XCTUnwrap(view.keyCommands?.last { $0.input == "\r" && $0.modifierFlags == .shift })
        _ = view.perform(command.action, with: command)
        XCTAssertEqual(view.text, "\n")
    }

    @MainActor func testEnterSendsOnlyForChatAndNeverWhileConfirmingKana() {
        let view = JournalNativeTextView()
        let coordinator = JournalTypingCoordinator(text: .constant(""))
        coordinator.attach(view)
        let start = NSRange(location: 0, length: 0)
        XCTAssertFalse(view.consumeChatReturn("\n"))
        var sent = 0
        view.chatSend = { sent += 1 }
        XCTAssertFalse(coordinator.textView(view, shouldChangeTextIn: start, replacementText: "a"))
        XCTAssertNotNil(coordinator.composition?.state.composition)
        XCTAssertFalse(coordinator.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: "\n"))
        XCTAssertEqual(sent, 0)
        XCTAssertNil(coordinator.composition?.state.composition)
        XCTAssertFalse(coordinator.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: "\n"))
        XCTAssertEqual(sent, 1)
        coordinator.stop()
    }

    func testOrdinaryFeedbackAndReadySkipTheReaction() throws {
        let feedback = PracticeTurn(id: "try", role: "tutor", kind: "feedback", text: "Try again.", blocks: [], segments: [])
        var arrival = try XCTUnwrap(start()?.receiving(session([learner, feedback]), now: now))
        let step = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(step.instant, now + .milliseconds(320))
        arrival.advance(step)
        XCTAssertFalse(arrival.reacted)
        XCTAssertTrue(arrival.presenting(PracticeTranscriptRow.rows(for: [learner, feedback])).last?.typing == true)
        XCTAssertEqual(start("ready")?.nextStep?.instant, now + .milliseconds(150))
        XCTAssertEqual(start("message")?.nextStep?.instant, now + .milliseconds(320))
    }

    func testNoReplayOnErrorsOrHistoryAndNoGhostDotsAfterFinalApproval() throws {
        let history = [learner, receipt, question]
        XCTAssertNil(start("restart"))
        XCTAssertNil(start("retry"))
        XCTAssertNil(start()?.receiving(session([], error: "Try again")))
        XCTAssertNil(start("ready", after: history)?.receiving(session(history)))
        let fresh = try XCTUnwrap(start("message", after: history))
        XCTAssertFalse(fresh.presenting(PracticeTranscriptRow.rows(for: history)).contains { $0.popReaction })
        var plain = receipt
        plain.reinforcement = nil
        let finished = try XCTUnwrap(start()?.receiving(session([learner, plain], phase: "complete")))
        XCTAssertNil(finished.nextStep)
        XCTAssertFalse(finished.holding)
        XCTAssertTrue(finished.reacted)
    }

    private func start(_ action: String = "answer", after turns: [PracticeTurn] = []) -> PracticeArrival? {
        let request = PracticeRequest(requestId: "answer", expectedVersion: 2, action: action, text: ["message", "answer"].contains(action) ? learner.text : nil)
        return PracticeArrival(request, after: turns, now: now)
    }

    private func session(_ turns: [PracticeTurn], busy: Bool = false, error: String? = nil, phase: String = "exercise") -> PracticeSession {
        let state = PracticeState(phase: phase, topics: [], topicsReady: true, topicIds: [], topicIndex: 0, lesson: nil, turns: turns)
        return PracticeSession(id: "session", entryId: "entry", analysisId: "analysis", replyRevision: 0,
                               version: 3, busy: busy, error: error, pendingText: nil, state: state)
    }
}
