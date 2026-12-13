import SwiftUI

struct PracticeInvitation: View {
    let knownKanji: Set<Character>
    @State private var model: PracticeModel
    @State private var opened = false

    init(entry: JournalEntryModel, analysis: JournalAnalysis, knownKanji: Set<Character>) {
        self.knownKanji = knownKanji
        _model = State(initialValue: PracticeModel(entry: entry, analysis: analysis))
    }

    var body: some View {
        PracticeBubble(avatar: model.tutorAvatar) {
            VStack(alignment: .leading, spacing: 16) {
                PracticeText(text: "Would you like to work on a few points from this entry?", knownKanji: knownKanji)
                Button("Choose practice topics") { opened = true }
                    .buttonStyle(PracticeButtonStyle()).disabled(!model.loaded)
            }
        }.task {
            await model.restore()
            async let warm: Void = model.warmTopics()
            await model.portraits()
            await warm
        }
        .navigationDestination(isPresented: $opened) { PracticeView(model: model, knownKanji: knownKanji) }
    }
}

extension PracticeModel {
    var needsStatus: Bool {
        guard arrival == nil else { return false }
        if error != nil || session?.error != nil { return true }
        if introduction != .settled { return false }
        return sending || session?.busy == true || draft.pending != nil
    }
}

struct PracticeStatus: View {
    let model: PracticeModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = model.error ?? model.session?.error {
                Text(error).foregroundStyle(.red)
                Button("Retry") { Task { await model.retry() } }.buttonStyle(PracticeButtonStyle(secondary: true)).disabled(model.sending)
                if model.session != nil {
                    Button("Reload practice") { Task { await model.refresh() } }.disabled(model.sending)
                }
            } else if model.sending || model.session?.busy == true {
                ProgressView(model.session?.pendingText == nil ? "Your tutor is preparing your practice…" : "Your tutor is reading your reply…")
            } else if model.draft.pending != nil {
                Text("Sending was interrupted. Retry to send the same response.")
                Button("Retry") { Task { await model.retry() } }.buttonStyle(PracticeButtonStyle(secondary: true))
            }
        }
    }
}
