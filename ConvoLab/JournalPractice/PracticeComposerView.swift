import SwiftUI

struct PracticeComposerView: View {
    @Bindable var model: PracticeModel
    var body: some View {
        PracticeBubble(learner: true, avatar: model.narratorAvatar) {
            VStack(alignment: .trailing, spacing: 18) {
                JournalWritingField(text: $model.reply, label: model.asking ? "Your message" : "Your answer", placeholder: "返事を書く…", minimumLines: 1, requestChoice: false, showsDoneButton: true)
                    .disabled(model.busy || model.session?.error != nil)
                PracticeReplyActions(model: model)
            }
        }
    }
}

struct PracticeActions: View {
    @Bindable var model: PracticeModel
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { buttons }
            VStack(alignment: .leading, spacing: 16) { buttons }
        }.disabled(model.busy || model.session?.error != nil)
    }

    @ViewBuilder private var buttons: some View {
        if model.session?.state.phase == "explanation" {
            Button("I understand") { Task { await model.send("ready") } }.buttonStyle(PracticeButtonStyle())
        }
        if model.session?.state.phase == "feedback" {
            Button("Another example, please") { Task { await model.send("another") } }.buttonStyle(PracticeButtonStyle())
        }
        if let state = model.session?.state, state.phase == "feedback" || state.turns.contains(where: { $0.kind == "correct" }) {
            Button("Let’s move on") { Task { await model.send("next") } }.buttonStyle(PracticeButtonStyle(secondary: true))
        }
        Button("Say something else") { model.asking = true }.buttonStyle(PracticeButtonStyle(secondary: true))
    }
}
