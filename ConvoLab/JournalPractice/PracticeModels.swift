import Foundation

nonisolated struct PracticeBlock: Codable, Sendable, Equatable {
    let speaker: String
    let text: String
    let translation: String
}
nonisolated struct PracticeTopic: Codable, Sendable, Identifiable {
    let id: String
    let title: String
    let kind: String
    let reason: String
}
nonisolated struct PracticeTeaching: Codable, Sendable {
    let title: String
    let explanation: String
    let examples: [PracticeBlock]
}
nonisolated struct PracticeExercise: Codable, Sendable {
    let format: String
    let instruction: String
    let blocks: [PracticeBlock]
}
nonisolated struct PracticeLesson: Codable, Sendable {
    let teaching: PracticeTeaching
    let exercise: PracticeExercise
}
nonisolated struct PracticeTurn: Codable, Sendable, Identifiable {
    let id: String
    let role: String
    let kind: String
    let text: String
    let blocks: [PracticeBlock]
    let segments: [JournalSegment]
    var reinforcement: String?
}

/// Pair adjacent receipts for display only. Keep the wire turns intact for session actions.
nonisolated struct PracticeTranscriptRow: Identifiable {
    let turn: PracticeTurn
    let receipt: PracticeTurn?

    // The scroll reader targets the receipt as soon as a correct answer arrives.
    var id: String { receipt?.id ?? turn.id }
    var note: String? {
        guard let text = receipt?.reinforcement?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    static func rows(for turns: [PracticeTurn]) -> [Self] {
        var remaining = turns[...]
        var rows: [Self] = []
        while let turn = remaining.popFirst() {
            let paired = turn.role == "learner" && turn.kind == "answer"
                && remaining.first?.role == "tutor" && remaining.first?.kind == "correct"
            rows.append(Self(turn: turn, receipt: paired ? remaining.popFirst() : nil))
        }
        return rows
    }
}
nonisolated struct PracticeState: Codable, Sendable {
    let phase: String
    let topics: [PracticeTopic]
    let topicsReady: Bool
    let topicIds: [String]
    let topicIndex: Int
    let lesson: PracticeLesson?
    let turns: [PracticeTurn]
}
nonisolated struct PracticeSession: Codable, Sendable, Identifiable {
    let id: String
    let entryId: String
    let analysisId: String
    let replyRevision: Int
    let version: Int
    let busy: Bool
    let error: String?
    let pendingText: String?
    let state: PracticeState
}
nonisolated struct PracticeRequest: Codable, Sendable {
    let requestId: String
    let expectedVersion: Int
    let action: String
    var text: String?
    var topicIds: [String]?
}
