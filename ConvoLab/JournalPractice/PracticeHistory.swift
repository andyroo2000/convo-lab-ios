/// Only the active point belongs to the server's graded transcript. Retain
/// earlier points for scrollback for the lifetime of this practice model.
nonisolated struct PracticeHistory {
    private(set) var points: [PracticeState] = []

    mutating func record(from previous: PracticeSession?, to current: PracticeSession) {
        guard let previous, previous.version <= current.version else { return }
        guard sameLesson(previous, current) else {
            points.removeAll()
            return
        }
        let before = previous.state
        guard before.topicIndex < current.state.topicIndex,
              before.lesson != nil || !before.turns.isEmpty else { return }
        points.append(before)
    }

    private func sameLesson(_ previous: PracticeSession, _ current: PracticeSession) -> Bool {
        let before = previous.state
        let after = current.state
        return previous.id == current.id && previous.entryId == current.entryId
            && previous.analysisId == current.analysisId && previous.replyRevision == current.replyRevision
            && before.showsLesson && after.showsLesson
            && before.topicIds == after.topicIds && before.topicIndex <= after.topicIndex
    }
}
