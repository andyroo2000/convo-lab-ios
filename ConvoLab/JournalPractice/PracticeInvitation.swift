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
        VStack(alignment: .leading, spacing: 24) {
            PracticeBubble(avatar: model.tutorAvatar) {
                VStack(alignment: .leading, spacing: 16) {
                    PracticeText(text: "Would you like to work on a few points from this entry?", knownKanji: knownKanji)
                    if model.session == nil {
                        Button("Choose practice topics") { Task { await model.prepare() } }.buttonStyle(PracticeButtonStyle()).disabled(model.busy)
                    }
                }
            }
            if let session = model.session, !session.busy {
                if session.state.phase == "topics" && session.state.topicsReady {
                    PracticeTopicsView(model: model, knownKanji: knownKanji) {
                        Task { await model.send("select"); if model.error == nil { opened = true } }
                    }
                } else { Button("Open practice") { opened = true }.buttonStyle(PracticeButtonStyle()) }
            }
            PracticeStatus(model: model)
        }.task {
            await model.restore()
            await model.refresh()
            async let warm: Void = model.warmTopics()
            await model.portraits()
            await warm
        }
            .task(id: "\(opened):\(model.session?.busy == true)") { if !opened { await model.watch() } }
            .onDisappear { Task { await model.flush() } }
            .navigationDestination(isPresented: $opened) { PracticeView(model: model, knownKanji: knownKanji) }
    }
}

struct PracticeStatus: View {
    let model: PracticeModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.session?.busy == true || model.sending { ProgressView(model.session?.pendingText == nil ? "Your tutor is preparing your practice…" : "Your tutor is reading your reply…") }
            if let error = model.error ?? model.session?.error {
                Text(error).foregroundStyle(.red)
                Button("Retry") { Task { await model.retry() } }.buttonStyle(PracticeButtonStyle(secondary: true)).disabled(model.sending)
                Button("Reload practice") { Task { await model.refresh() } }
            } else if model.draft.pending != nil && !model.sending {
                Text("Sending was interrupted. Retry to send the same response.")
                Button("Retry") { Task { await model.retry() } }.buttonStyle(PracticeButtonStyle(secondary: true))
            }
        }
    }
}
