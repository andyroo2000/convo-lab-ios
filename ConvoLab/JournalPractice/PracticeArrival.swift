import Foundation

/// Presentation for one local send. Never persisted, restored or started by polling or retry.
nonisolated struct PracticeArrival {
    typealias Instant = ContinuousClock.Instant
    enum Phase {
        case submitted, reacting, typing, paused, retyping, revealing, revealed

        var duration: Double { self == .reacting ? 0.48 : 0.4 }
    }
    struct Step: Equatable {
        let requestID: String
        let phase: Phase
        let instant: Instant
    }

    let request: PracticeRequest
    private let history: Set<String>
    private var presentationIDs: [String: String]
    private var incoming: String { request.requestId + "-incoming" }
    private var hidesReply: Bool { phase != .revealing && holding }
    private let reactionTime: Instant
    private var due: Instant
    private var ready: Phase?
    private(set) var phase = Phase.submitted
    private(set) var reacted = false
    private(set) var lateQuestionID: String?
    var holding: Bool { phase != .revealed }

    static func enabled(active: Bool, reduceMotion: Bool, voiceOver: Bool) -> Bool {
        active && !reduceMotion && !voiceOver
    }

    init?(_ request: PracticeRequest, after turns: [PracticeTurn], previous: Self? = nil, now: Instant = .now) {
        guard ["ready", "answer", "message", "another"].contains(request.action) else { return nil }
        self.request = request
        history = Set(turns.map(\.id))
        presentationIDs = previous?.presentationIDs ?? [:]
        // The sent bubble lands after 400 ms. Show pending feedback sooner
        // than a confirmed reaction, so a long review never looks stuck.
        due = now + .milliseconds(request.text == nil ? 150 : 1200)
        reactionTime = now + .milliseconds(1867)
    }

    private var destination: Phase? {
        switch phase {
        case .submitted: reacted ? .reacting : .typing
        case .reacting: ready == .revealed ? .revealed : .typing
        case .typing: ready ?? .paused
        case .paused: ready ?? .retyping
        case .retyping: ready
        case .revealing: .revealed
        case .revealed: nil
        }
    }

    var nextStep: Step? {
        guard let destination else { return nil }
        let deadline = destination == .reacting ? reactionTime : due
        return Step(requestID: request.requestId, phase: destination, instant: deadline)
    }

    mutating func advance(_ step: Step, now: Instant = .now) {
        guard step == nextStep else { return }
        phase = step.phase
        switch phase {
        case .reacting: due = now + .milliseconds(1133)
        case .typing: due = now + .milliseconds(2200)
        case .paused: due = now + .milliseconds(1267)
        case .retyping: due = now
        case .revealing: due = now + .milliseconds(400)
        default: break
        }
    }

    func receiving(_ session: PracticeSession, now: Instant = .now) -> Self? {
        guard session.error == nil else { return nil }
        let rows = PracticeTranscriptRow.rows(for: session.state.turns, complete: session.state.phase == "complete")
        let fresh = rows.filter { !history.contains($0.id) }
        let positive = fresh.contains { $0.reaction != nil }
        let hasTutor = fresh.contains { $0.turn.role == "tutor" }
        guard session.busy || hasTutor || positive else { return nil }
        var next = self
        next.identify(fresh)
        if hasTutor { next.ready = .revealing }
        else if !session.busy { next.ready = .revealed }
        next.updateDeadline(positive: positive, now: now)
        next.reacted = positive
        return next
    }

    private mutating func updateDeadline(positive: Bool, now: Instant) {
        // A response during the pause cancels the restart. Preserve the first
        // typing pass, and give a newly confirmed smile its own time onscreen.
        if phase == .paused, ready != nil, !reacted { due = now }
        guard positive, !reacted else { return }
        switch phase {
        case .typing, .paused, .retyping: due = max(due, now + .milliseconds(1133))
        default: break
        }
    }

    // Retain identities across both server acknowledgement and the next local send.
    private mutating func identify(_ fresh: [PracticeTranscriptRow]) {
        if let tutor = fresh.first(where: { $0.turn.role == "tutor" }) { presentationIDs[tutor.id] = incoming }
        if let learner = fresh.first(where: { $0.turn.role == "learner" }) { presentationIDs[learner.id] = request.requestId }
        if phase == .revealed, let last = fresh.last, last.turn.isQuestion { lateQuestionID = last.id }
    }

    func presenting(_ rows: [PracticeTranscriptRow]) -> [PracticeTranscriptRow] {
        var result = rows.compactMap(present)
        if hidesReply, let text = request.text, result.allSatisfy({ history.contains($0.id) }) {
            result.append(Self.placeholder(request.requestId, speaker: "learner", text: text, motion: .pop))
        }
        if let dots = dotsMotion {
            result.append(Self.placeholder(incoming, speaker: "tutor", text: "", motion: dots))
        }
        return result
    }

    private var dotsMotion: PracticeBubbleMotion? {
        switch phase {
        case .typing: .typing
        case .paused: .paused
        case .retyping: .retyping
        default: nil
        }
    }

    private func present(_ source: PracticeTranscriptRow) -> PracticeTranscriptRow? {
        var row = source
        row.presentationID = presentationIDs[row.id]
        guard !history.contains(row.id) else { return row }
        if hidesReply && row.turn.role == "tutor" { return nil }
        if phase == .submitted { row.reaction = nil }
        row.popReaction = row.reaction != nil
        row.motion = .pop
        return row
    }

    private static func placeholder(_ id: String, speaker: String, text: String, motion: PracticeBubbleMotion) -> PracticeTranscriptRow {
        let turn = PracticeTurn(id: id, role: speaker, kind: "pending", text: text, blocks: [], segments: [])
        return PracticeTranscriptRow(turn: turn, motion: motion)
    }
}
