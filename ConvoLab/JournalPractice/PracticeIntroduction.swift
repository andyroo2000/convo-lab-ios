import SwiftUI

/// Transient presentation only. Opening saved teaching or receiving a clarification
/// on the same point must never play the introduction again.
nonisolated enum PracticeIntroduction {
    case bridgeTyping, bridgeRevealing, pause, notesTyping, waiting, notesRevealing, readingNext
    case reading, typing, revealing, settled

    func receiving(from previous: PracticeSession?, to current: PracticeSession, continuing: Bool) -> Self {
        guard current.state.showsLesson, current.error == nil, current.state.turns.isEmpty else { return .settled }
        if !continuing { return Self.starts(from: previous, to: current) ? .reading : self }
        if previous?.state.topicIndex != current.state.topicIndex { return .bridgeTyping }
        // Retry or resume can keep the current index, without a lesson yet.
        if self == .settled, previous?.state.lesson == nil { return Self.resume(current) }
        if self == .waiting { return Self.resume(current) }
        return self
    }

    private static func resume(_ current: PracticeSession) -> Self {
        if current.state.lesson != nil { return .notesRevealing }
        return current.busy ? .waiting : .settled
    }

    var showsNotes: Bool {
        self != .bridgeTyping && self != .bridgeRevealing && self != .pause
    }

    var typingNotes: Bool { notesMotion.typingDots }
    var showsPrompt: Bool { self == .typing || self == .revealing || self == .settled }

    static func starts(from previous: PracticeSession?, to current: PracticeSession) -> Bool {
        guard let previous, previous.id == current.id, current.error == nil, !current.busy else { return false }
        let state = current.state
        guard state.phase == "explanation", state.lesson != nil, state.turns.isEmpty else { return false }
        return previous.state.phase != "explanation" || previous.state.topicIndex != state.topicIndex
            || previous.state.lesson == nil
    }

    var bridgeMotion: PracticeBubbleMotion {
        switch self {
        case .bridgeTyping: .typing
        case .bridgeRevealing: .pop
        default: .still
        }
    }

    var notesMotion: PracticeBubbleMotion {
        switch self {
        case .notesTyping, .waiting: .typing
        case .notesRevealing: .pop
        default: .still
        }
    }

    var promptMotion: PracticeBubbleMotion {
        switch self {
        case .typing: .typing
        case .revealing: .pop
        default: .still
        }
    }

    var next: (stage: Self, delay: Duration)? {
        switch self {
        case .bridgeTyping: (.bridgeRevealing, .milliseconds(1400))
        case .bridgeRevealing: (.pause, .milliseconds(400))
        case .pause: (.notesTyping, .milliseconds(330))
        case .notesTyping: (.notesRevealing, .milliseconds(1750))
        case .notesRevealing: (.readingNext, .milliseconds(400))
        case .readingNext: (.typing, .milliseconds(1080))
        case .reading: (.typing, .milliseconds(600))
        case .typing: (.revealing, .milliseconds(2200))
        case .revealing: (.settled, .milliseconds(400))
        case .waiting, .settled: nil
        }
    }
}

extension PracticeModel {
    func advanceIntroduction() async {
        let stage = introduction
        guard let next = stage.next else { return }
        do { try await Task.sleep(for: next.delay) }
        catch { return }
        guard animatesReplies, !Task.isCancelled, stage == introduction else { return }
        introduction = next.stage == .notesRevealing && session?.state.lesson == nil ? .waiting : next.stage
    }
}

nonisolated extension PracticeState {
    var hasNextPoint: Bool { topicIndex + 1 < topicIds.count }

    var showsLesson: Bool {
        ["explanation", "exercise", "feedback"].contains(phase)
    }

    var pointTitle: String {
        guard topicIds.indices.contains(topicIndex) else { return "Practice" }
        let id = topicIds[topicIndex]
        return topics.first { $0.id == id }?.title ?? lesson?.teaching.title ?? "Practice"
    }

    var canAdvance: Bool {
        guard showsLesson else { return false }
        if !hasNextPoint || phase == "feedback" { return true }
        return phase == "exercise" && turns.contains(where: \.isConfirmation)
    }
}
