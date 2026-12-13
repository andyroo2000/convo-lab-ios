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
        let deadline = ContinuousClock.now + .seconds(5)
        while model.arrival?.holding == true && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(model.arrival?.phase, .revealed)
        model.arrival = start("answer")
        model.error = "Please retry."
        XCTAssertNil(model.arrival)
    }

    func testFastGradeWaitsForReactionAndPopsFullReplyAfterOneTypingPass() throws {
        let turns = [learner, receipt, question]
        let rows = PracticeTranscriptRow.rows(for: turns)
        var arrival = try XCTUnwrap(start()?.receiving(session(turns), now: now))
        let first = arrival.presenting(rows)
        XCTAssertEqual(first.map(\.id), ["answer"])
        XCTAssertNil(first[0].reaction)
        XCTAssertEqual(first[0].motion, .pop)
        let pop = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(pop.instant, now + .milliseconds(1867))
        arrival.advance(pop, now: pop.instant)
        XCTAssertTrue(arrival.presenting(rows)[0].popReaction)
        let typing = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(typing.instant, now + .milliseconds(3000))
        arrival.advance(typing, now: typing.instant)
        let dots = try XCTUnwrap(arrival.presenting(rows).last)
        XCTAssertTrue(dots.typing)
        XCTAssertNil(dots.note)
        let reveal = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(reveal.instant, now + .milliseconds(5200))
        arrival.advance(reveal, now: reveal.instant)
        let reply = try XCTUnwrap(arrival.presenting(rows).last)
        XCTAssertEqual(reply.bubbleID, dots.bubbleID)
        XCTAssertEqual(reply.motion, .pop)
        XCTAssertNotEqual(reply.motion.surface, dots.motion.surface)
        XCTAssertEqual(reply.note, "That’s right. Great.")
        XCTAssertEqual(reply.turn.text, question.text)
        XCTAssertTrue(arrival.holding)
        let ready = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(ready.instant, now + .milliseconds(5600))
        arrival.advance(ready)
        XCTAssertFalse(arrival.holding)
    }

    func testSlowReplyUsesActualWaitAndLaterQuestionDoesNotReplayTheNote() throws {
        var arrival = try XCTUnwrap(start()?.receiving(session([], busy: true), now: now))
        XCTAssertEqual(arrival.presenting([]).first?.turn.text, learner.text)
        let typing = try XCTUnwrap(arrival.nextStep)
        arrival.advance(typing, now: typing.instant)
        let pause = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(pause.phase, .paused)
        let waiting = [learner, receipt]
        arrival = try XCTUnwrap(arrival.receiving(session(waiting, busy: true), now: now + .seconds(3)))
        let reveal = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(reveal.phase, .revealing)
        XCTAssertEqual(reveal.instant, now + .milliseconds(4133))
        arrival.advance(pause, now: pause.instant)
        XCTAssertEqual(arrival.phase, .typing)
        arrival.advance(reveal, now: reveal.instant)
        arrival.advance(try XCTUnwrap(arrival.nextStep))
        let standalone = arrival.presenting(PracticeTranscriptRow.rows(for: waiting))
        let ready = waiting + [question]
        arrival = try XCTUnwrap(arrival.receiving(session(ready), now: now + .seconds(6)))
        let reply = arrival.presenting(PracticeTranscriptRow.rows(for: ready))
        XCTAssertEqual(reply.map(\.bubbleID), standalone.map(\.bubbleID))
        XCTAssertEqual(reply.last?.note, standalone.last?.note)
        XCTAssertEqual(arrival.lateQuestionID, question.id)
        XCTAssertNil(arrival.nextStep)
        let request = PracticeRequest(requestId: "second", expectedVersion: 3, action: "answer", text: "そうです")
        let next = try XCTUnwrap(PracticeArrival(request, after: ready, previous: arrival))
        let displayed = next.presenting(PracticeTranscriptRow.rows(for: ready))
        XCTAssertEqual(displayed.map(\.bubbleID), reply.map(\.bubbleID) + ["second"])
        XCTAssertFalse(displayed.contains { $0.popReaction })
    }

    private func pendingPause() throws -> PracticeArrival {
        var arrival = try XCTUnwrap(start())
        let typing = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(typing.instant, now + .milliseconds(1200))
        arrival.advance(typing, now: typing.instant)
        let dots = try XCTUnwrap(arrival.presenting([]).last)
        let pause = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(pause.instant, now + .milliseconds(3400))
        arrival.advance(pause, now: pause.instant)
        let hidden = try XCTUnwrap(arrival.presenting([]).last)
        XCTAssertEqual(hidden.motion, .paused)
        XCTAssertEqual(hidden.bubbleID, dots.bubbleID)
        XCTAssertEqual(hidden.motion.surface, dots.motion.surface)
        return arrival
    }

    func testStillPendingRestartsOnlyOnceAndWaitsForCorrectReceipt() throws {
        var arrival = try pendingPause()
        let restart = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(restart.instant, now + .milliseconds(4667))
        arrival.advance(restart, now: restart.instant)
        XCTAssertEqual(arrival.presenting([]).last?.motion, .retyping)
        XCTAssertNil(arrival.nextStep)
        let ready = session([learner, receipt, question])
        arrival = try XCTUnwrap(arrival.receiving(ready, now: now + .seconds(6)))
        let reveal = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(reveal.phase, .revealing)
        XCTAssertEqual(reveal.instant, now + .milliseconds(7133))
        let repeated = try XCTUnwrap(arrival.receiving(ready, now: now + .milliseconds(6500)))
        XCTAssertEqual(repeated.nextStep, reveal)
    }

    func testCorrectionDuringPauseSkipsRestartAndNeverPopsASmile() throws {
        var arrival = try pendingPause()
        let stale = try XCTUnwrap(arrival.nextStep)
        let turns = [learner, question]
        let received = now + .seconds(4)
        arrival = try XCTUnwrap(arrival.receiving(session(turns), now: received))
        let reply = try XCTUnwrap(arrival.nextStep)
        XCTAssertEqual(reply.phase, .revealing)
        XCTAssertEqual(reply.instant, received)
        arrival.advance(stale, now: stale.instant)
        XCTAssertEqual(arrival.phase, .paused)
        arrival.advance(reply, now: received)
        let rows = arrival.presenting(PracticeTranscriptRow.rows(for: turns))
        XCTAssertFalse(rows.contains { $0.popReaction || $0.typing })
        XCTAssertEqual(rows.last?.motion, .pop)
    }

    func testCorrectReceiptDuringPauseHoldsBadgeWithoutRestarting() throws {
        var arrival = try pendingPause()
        let ready = session([learner, receipt, question])
        arrival = try XCTUnwrap(arrival.receiving(ready, now: now + .seconds(4)))
        XCTAssertEqual(arrival.nextStep?.phase, .revealing)
        XCTAssertEqual(arrival.nextStep?.instant, now + .milliseconds(5133))
        XCTAssertNil(arrival.receiving(session([], error: "Try again")))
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
        XCTAssertEqual(step.instant, now + .milliseconds(1200))
        arrival.advance(step)
        XCTAssertFalse(arrival.reacted)
        XCTAssertTrue(arrival.presenting(PracticeTranscriptRow.rows(for: [learner, feedback])).last?.typing == true)
        XCTAssertEqual(start("ready")?.nextStep?.instant, now + .milliseconds(150))
        XCTAssertEqual(start("message")?.nextStep?.instant, now + .milliseconds(1200))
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
        XCTAssertTrue(finished.reacted)
        var ending = finished
        let reaction = try XCTUnwrap(ending.nextStep)
        XCTAssertEqual(reaction.phase, .reacting)
        ending.advance(reaction, now: reaction.instant)
        XCTAssertEqual(ending.nextStep?.phase, .revealed)
        XCTAssertFalse(ending.presenting([]).contains { $0.typing })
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
