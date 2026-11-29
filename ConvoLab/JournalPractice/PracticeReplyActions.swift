import SwiftUI

struct PracticeReplyActions: View {
    @Bindable var model: PracticeModel
    var body: some View {
        HStack(spacing: 16) {
            if model.asking { Button("Cancel") { dismissKeyboard(); model.asking = false }.disabled(model.busy) }
            Button(model.asking ? "Send message" : "Submit answer") {
                dismissKeyboard()
                Task { await model.send(model.asking ? "message" : "answer") }
            }.buttonStyle(PracticeButtonStyle()).disabled(cannotSubmit)
        }
    }
    private var cannotSubmit: Bool {
        model.busy || model.session?.error != nil || model.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.reply.count > 3000
    }
    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

struct PracticeKeyboardDock: ViewModifier {
    @Bindable var model: PracticeModel
    @State private var dock = JournalKeyboardDock()
    func body(content: Content) -> some View {
        content
            .environment(\.journalWritingFocus, { dock.focusedWindow = $0 })
            .environment(\.journalCandidateBarVisibility, { dock.showsIPadCandidates = $0 })
            .safeAreaInset(edge: dock.actionEdge ?? .bottom, spacing: 0) {
                if dock.actionEdge != nil && model.showsComposer {
                    PracticeReplyActions(model: model).padding(12).frame(maxWidth: .infinity, alignment: .trailing).background(PracticeStyle.green)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                dock.keyboardFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in dock.keyboardFrame = .zero }
            .scrollDismissesKeyboard(.interactively)
    }
}
