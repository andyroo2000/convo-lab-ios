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

    var isAnswer: Bool { role == "learner" && kind == "answer" }
    var isConfirmation: Bool { role == "tutor" && kind == "correct" }
    var isQuestion: Bool { role == "tutor" && kind == "question" }

    var tutorNote: String? {
        guard isConfirmation, let text = reinforcement?.trimmingCharacters(in: .whitespacesAndNewlines),
              let first = text.first else { return nil }
        let normalized = text.lowercased().replacingOccurrences(of: "’", with: "'")
        if normalized.hasPrefix("that's right") { return text }
        return first.isUppercase ? "That’s right. \(text)" : "That’s right, \(text)"
    }
}

/// Pair adjacent receipts for display only. Keep the wire turns intact for session actions.
nonisolated struct PracticeTranscriptRow: Identifiable {
    let turn: PracticeTurn
    var reaction: String?
    var note: String?
    var id: String { turn.id }
    var presentationID: String?
    var bubbleID: String { presentationID ?? id }
    var motion = PracticeBubbleMotion.still
    var typing: Bool { motion.typingDots }
    var popReaction = false

    var needsCue: Bool {
        let prompt = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return note != nil && turn.isQuestion && !prompt.lowercased().hasPrefix("now try this one")
    }

    static func rows(for turns: [PracticeTurn], complete: Bool = false) -> [Self] {
        var remaining = turns[...]
        var rows: [Self] = []
        var reactions = PracticeReactions()
        while let turn = remaining.popFirst() {
            guard turn.isAnswer, remaining.first?.isConfirmation == true else {
                rows.append(Self(turn: turn, note: turn.tutorNote))
                continue
            }
            let receipt = remaining.removeFirst()
            rows.append(Self(turn: turn, reaction: reactions.next(for: receipt.id)))
            if let note = receipt.tutorNote {
                // Keep a standalone tutor note while waiting, on retry, or at the end of a lesson.
                let tutor = remaining.first?.isQuestion == true ? remaining.removeFirst() : receipt
                rows.append(Self(turn: tutor, note: note))
            }
        }
        guard complete else { return rows }
        guard let last = turns.last, last.isConfirmation else { return [] }
        // Filter after pairing to retain the same emoji as in the full conversation.
        let visible = turns.dropLast().last?.isAnswer == true ? turns.suffix(2) : turns.suffix(1)
        return rows.filter { row in visible.contains { $0.id == row.id } }
    }

    static func scrollTarget(for turns: [PracticeTurn]) -> String? {
        let tail = turns.last?.isQuestion == true ? turns.dropLast() : turns[...]
        guard let receipt = tail.last, receipt.isConfirmation else { return nil }
        guard let answer = tail.dropLast().last, answer.isAnswer else { return receipt.id }
        return answer.id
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
