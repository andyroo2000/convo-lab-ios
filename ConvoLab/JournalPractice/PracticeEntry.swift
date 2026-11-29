import SwiftUI

struct PracticeEntry: View {
    let entry: JournalEntryModel
    let rootID: String
    let analysis: JournalAnalysis
    let knownKanji: Set<Character>
    let refresh: () async -> Bool
    @State private var legacy: Bool

    init(entry: JournalEntryModel, rootID: String, analysis: JournalAnalysis, knownKanji: Set<Character>, refresh: @escaping () async -> Bool) {
        self.entry = entry; self.rootID = rootID; self.analysis = analysis; self.knownKanji = knownKanji; self.refresh = refresh
        let saved = Self.hasSavedAnswer(entry, analysis)
        _legacy = State(initialValue: saved)
    }
    var body: some View {
        if legacy {
            JournalConversationComposer(entry: entry, rootID: rootID, analysis: analysis, knownKanji: knownKanji) {
                let loaded = await refresh()
                if loaded { legacy = false }
                return loaded
            }
        } else {
            PracticeInvitation(entry: entry, analysis: analysis, knownKanji: knownKanji)
        }
    }
    private static func hasSavedAnswer(_ entry: JournalEntryModel, _ analysis: JournalAnalysis) -> Bool {
        do {
            let draft = try JournalAnswerStorage(directory: entry.store.storage.directory, entryID: entry.id, analysisID: analysis.id).load()
            return !draft.answer.isEmpty || draft.request != nil
        } catch { return true }
    }
}
