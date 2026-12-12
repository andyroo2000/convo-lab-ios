import SwiftUI

struct PracticeComposerView: View {
    @Bindable var model: PracticeModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if model.asking {
                Button { model.changeReplyMode(asking: false) } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 48).contentShape(Rectangle())
                }.foregroundStyle(PracticeStyle.accent)
                    .accessibilityLabel(model.session?.state.phase == "exercise" ? "Back to answer" : "Back to choices")
            }
            JournalWritingField(text: $model.reply, label: model.asking ? "Your message" : "Your answer",
                                placeholder: model.asking ? "先生にメッセージ…" : "返事を書く…",
                                minimumLines: 1, requestChoice: false, autofocus: model.asking, chatSend: send)
                .id(model.step)
                .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 48)
                .background(.white, in: .rect(cornerRadius: 24))
                .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(PracticeStyle.greenBorder))
            if hasText {
                Button(action: send) {
                    Image(systemName: "paperplane.fill").font(.system(size: 21)).rotationEffect(.degrees(45))
                        .foregroundStyle(.white).frame(width: 48, height: 48)
                        .background(PracticeStyle.accent, in: Circle())
                }.accessibilityLabel(model.asking ? "Send message" : "Send answer")
                    .disabled(model.reply.count > 3000)
                    .transition(.scale(scale: 0.72).combined(with: .opacity))
            }
        }.animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hasText)
        if model.reply.count > 3000 { Text("Limit your reply to 3,000 characters.").foregroundStyle(.red) }
    }

    private var hasText: Bool { !model.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func send() {
        guard hasText, !model.busy, model.session?.error == nil, model.reply.count <= 3000 else { return }
        let action = model.asking ? "message" : "answer"
        model.dismissKeyboard()
        Task { await model.send(action) }
    }
}

struct PracticeActions: View {
    let model: PracticeModel
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buttons }
            VStack(spacing: 10) { buttons }
        }
    }

    @ViewBuilder private var buttons: some View {
        let teaching = model.session?.state.phase == "explanation"
        Button(teaching ? "I understand" : "Let’s move on") {
            Task { await model.send(teaching ? "ready" : "next") }
        }.buttonStyle(PracticeButtonStyle(secondary: true, compact: true))
        Button("Say something else") { model.changeReplyMode(asking: true) }
            .buttonStyle(PracticeButtonStyle(secondary: true, compact: true))
    }
}
