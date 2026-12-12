import SwiftUI

/// Transient presentation only. Opening saved teaching or receiving a clarification
/// on the same point must never play the introduction again.
nonisolated enum PracticeIntroduction {
    case reading, typing, revealing, settled

    static func starts(from previous: PracticeSession?, to current: PracticeSession) -> Bool {
        guard let previous, previous.id == current.id, current.error == nil, !current.busy else { return false }
        let state = current.state
        guard state.phase == "explanation", state.lesson != nil, state.turns.isEmpty else { return false }
        return previous.state.phase != "explanation" || previous.state.topicIndex != state.topicIndex
            || previous.state.lesson == nil
    }

    var next: (stage: Self, delay: Duration, duration: Double)? {
        switch self {
        case .reading: (.typing, .milliseconds(450), 0.30)
        case .typing: (.revealing, .milliseconds(1080), 0.52)
        case .revealing: (.settled, .milliseconds(520), 0.24)
        case .settled: nil
        }
    }
}

extension PracticeModel {
    func advanceIntroduction() async {
        guard let next = introduction.next else { return }
        do { try await Task.sleep(for: next.delay) }
        catch { return }
        guard animatesReplies, !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: next.duration)) { introduction = next.stage }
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
