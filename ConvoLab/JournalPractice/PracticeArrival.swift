import Foundation

/// Presentation for one local send. Never persisted, restored or started by polling or retry.
nonisolated struct PracticeArrival {
    typealias Instant = ContinuousClock.Instant
    enum Phase { case submitted, typing, revealed }
    struct Step: Equatable {
        let requestID: String
        let phase: Phase
        let instant: Instant
    }

    let request: PracticeRequest
    private let history: Set<String>
    private var dotsAt: Instant
    private var replyReady = false
    private(set) var phase = Phase.submitted
    private(set) var reacted = false
    private(set) var lateQuestionID: String?
    var holding: Bool { phase != .revealed }

    static func enabled(active: Bool, reduceMotion: Bool, voiceOver: Bool) -> Bool {
        active && !reduceMotion && !voiceOver
    }

    init?(_ request: PracticeRequest, after turns: [PracticeTurn], now: Instant = .now) {
        guard ["ready", "answer", "message", "next", "another"].contains(request.action) else { return nil }
        self.request = request
        history = Set(turns.map(\.id))
        dotsAt = now + .milliseconds(request.action == "answer" ? 210 : 0)
    }

    var nextStep: Step? {
        if phase == .submitted { return Step(requestID: request.requestId, phase: .typing, instant: dotsAt) }
        guard phase == .typing, replyReady else { return nil }
        return Step(requestID: request.requestId, phase: .revealed, instant: dotsAt + .milliseconds(510))
    }

    mutating func advance(_ step: Step) {
        guard step == nextStep else { return }
        phase = step.phase
    }

    func receiving(_ session: PracticeSession, now: Instant = .now) -> Self? {
        guard session.error == nil else { return nil }
        let rows = PracticeTranscriptRow.rows(for: session.state.turns, complete: session.state.phase == "complete")
        let fresh = rows.filter { !history.contains($0.id) }
        let positive = fresh.contains { $0.reaction != nil }
        let hasTutor = fresh.contains { $0.turn.role == "tutor" }
        guard session.busy || hasTutor || positive else { return nil }
        var next = self
        next.schedule(positive: positive, tutor: hasTutor, now: now)
        if phase == .revealed, let last = fresh.last, last.turn.isQuestion {
            next.lateQuestionID = last.id
        }
        next.reacted = positive
        next.replyReady = hasTutor
        if !session.busy && !hasTutor { next.phase = .revealed }
        return next
    }

    // A fast grade gets a beat for the badge. Never restart dots already shown during a slow request.
    private mutating func schedule(positive: Bool, tutor: Bool, now: Instant) {
        guard phase == .submitted, !reacted else { return }
        if positive { dotsAt = now + .milliseconds(210) }
        else if tutor { dotsAt = min(now, dotsAt) }
    }

    func presenting(_ rows: [PracticeTranscriptRow]) -> [PracticeTranscriptRow] {
        let incoming = request.requestId + "-incoming"
        let replyID = rows.first { $0.turn.role == "tutor" && !history.contains($0.id) }?.id
        var result = rows.compactMap { source -> PracticeTranscriptRow? in
            guard !history.contains(source.id) else { return source }
            var row = source
            if holding && row.turn.role == "tutor" { return nil }
            if row.id == replyID { row.presentationID = incoming }
            row.popReaction = row.reaction != nil
            return row
        }
        if holding, let text = request.text, !result.contains(where: { !history.contains($0.id) }) {
            result.append(Self.placeholder(request.requestId, speaker: "learner", text: text))
        }
        if phase == .typing { result.append(Self.placeholder(incoming, speaker: "tutor", text: "")) }
        return result
    }

    private static func placeholder(_ id: String, speaker: String, text: String) -> PracticeTranscriptRow {
        let turn = PracticeTurn(id: id, role: speaker, kind: "pending", text: text, blocks: [], segments: [])
        return PracticeTranscriptRow(turn: turn, typing: speaker == "tutor")
    }

    func scrollTarget(in state: PracticeState) -> String? {
        let rows = PracticeTranscriptRow.rows(for: state.turns, complete: state.phase == "complete")
        return presenting(rows).first { !history.contains($0.id) }?.bubbleID
    }
}
