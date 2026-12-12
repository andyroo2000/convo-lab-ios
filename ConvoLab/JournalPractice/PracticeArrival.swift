import Foundation

/// Presentation for one local send. Never persisted, restored or started by polling or retry.
nonisolated struct PracticeArrival {
    typealias Instant = ContinuousClock.Instant
    enum Phase {
        case submitted, reacting, typing, expanding, revealed

        var duration: Double {
            switch self {
            case .submitted: 0.32
            case .reacting: 0.36
            case .typing: 0.30
            case .expanding: 0.52
            case .revealed: 0.24
            }
        }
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
    private var hidesReply: Bool { phase != .expanding && holding }
    private var due: Instant
    private var replyReady = false
    private(set) var phase = Phase.submitted
    private(set) var reacted = false
    private(set) var lateQuestionID: String?
    var holding: Bool { phase != .revealed }

    static func enabled(active: Bool, reduceMotion: Bool, voiceOver: Bool) -> Bool {
        active && !reduceMotion && !voiceOver
    }

    init?(_ request: PracticeRequest, after turns: [PracticeTurn], previous: Self? = nil, now: Instant = .now) {
        guard ["ready", "answer", "message", "next", "another"].contains(request.action) else { return nil }
        self.request = request
        history = Set(turns.map(\.id))
        presentationIDs = previous?.presentationIDs ?? [:]
        due = now + .milliseconds(request.text == nil ? 150 : 320)
    }

    var nextStep: Step? {
        let destination: Phase
        switch phase {
        case .submitted: destination = reacted ? .reacting : .typing
        case .reacting: destination = .typing
        case .typing where replyReady: destination = .expanding
        case .expanding: destination = .revealed
        default: return nil
        }
        return Step(requestID: request.requestId, phase: destination, instant: due)
    }

    mutating func advance(_ step: Step, now: Instant = .now) {
        guard step == nextStep else { return }
        phase = step.phase
        switch phase {
        case .reacting: due = now + .milliseconds(420)
        case .typing: due = now + .milliseconds(1080)
        case .expanding: due = now + .milliseconds(520)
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
        // If grading outlasts the dots, give a newly confirmed reaction time to pop.
        if phase == .typing, positive, !reacted { next.due = max(due, now + .milliseconds(420)) }
        next.reacted = positive
        next.replyReady = hasTutor
        if !session.busy && !hasTutor { next.phase = .revealed }
        return next
    }

    // Retain identities across both server acknowledgement and the next local send.
    private mutating func identify(_ fresh: [PracticeTranscriptRow]) {
        if let tutor = fresh.first(where: { $0.turn.role == "tutor" }) { presentationIDs[tutor.id] = incoming }
        if let learner = fresh.first(where: { $0.turn.role == "learner" }) { presentationIDs[learner.id] = request.requestId }
        if phase == .revealed, let last = fresh.last, last.turn.isQuestion { lateQuestionID = last.id }
    }

    func presenting(_ rows: [PracticeTranscriptRow]) -> [PracticeTranscriptRow] {
        var result = rows.compactMap { source -> PracticeTranscriptRow? in
            var row = source
            row.presentationID = presentationIDs[row.id]
            guard !history.contains(row.id) else { return row }
            if hidesReply && row.turn.role == "tutor" { return nil }
            if phase == .submitted { row.reaction = nil }
            row.popReaction = row.reaction != nil
            return row
        }
        if hidesReply, let text = request.text, result.allSatisfy({ history.contains($0.id) }) {
            result.append(Self.placeholder(request.requestId, speaker: "learner", text: text))
        }
        if phase == .typing { result.append(Self.placeholder(incoming, speaker: "tutor", text: "")) }
        return result
    }

    private static func placeholder(_ id: String, speaker: String, text: String) -> PracticeTranscriptRow {
        let turn = PracticeTurn(id: id, role: speaker, kind: "pending", text: text, blocks: [], segments: [])
        return PracticeTranscriptRow(turn: turn, typing: speaker == "tutor")
    }
}
