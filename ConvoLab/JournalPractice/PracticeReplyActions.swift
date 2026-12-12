import SwiftUI

extension PracticeModel {
    func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func changeReplyMode(asking: Bool) {
        dismissKeyboard()
        self.asking = asking
    }

    var interactive: Bool {
        guard let session, !busy, session.error == nil else { return false }
        return ["exercise", "feedback", "explanation"].contains(session.state.phase)
    }
}

struct PracticeOptions: View {
    let model: PracticeModel

    var body: some View {
        if model.interactive, !model.asking, let state = model.session?.state, state.phase != "explanation" {
            Menu {
                if state.phase == "feedback" {
                    Button("Another example, please") { Task { await model.send("another") } }
                } else {
                    Button("Ask your tutor") { model.changeReplyMode(asking: true) }
                    if state.turns.contains(where: \.isConfirmation) {
                        Button("Skip to next point") {
                            model.dismissKeyboard()
                            Task { await model.send("next") }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
            }.accessibilityLabel("Practice options")
        }
    }
}

struct PracticeKeyboardDock: ViewModifier {
    let model: PracticeModel
    @State private var dock = JournalKeyboardDock()
    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if model.interactive {
                    VStack(spacing: 6) {
                        if model.showsComposer { PracticeComposerView(model: model) }
                        else { PracticeActions(model: model) }
                    }
                    .frame(maxWidth: 900).padding(.horizontal, 14).padding(.vertical, 12)
                    .padding(.bottom, dock.actionEdge == .top ? 48 : 0)
                    .frame(maxWidth: .infinity)
                    .background(model.showsComposer ? Color(red: 0.95, green: 0.95, blue: 0.91) : PracticeStyle.paper)
                    .overlay(alignment: .top) { Divider() }
                    .transition(.opacity.combined(with: .offset(y: 12)))
                }
            }
            .environment(\.journalWritingFocus, { dock.focusedWindow = $0 })
            .environment(\.journalCandidateBarVisibility, { dock.showsIPadCandidates = $0 })
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                dock.keyboardFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in dock.keyboardFrame = .zero }
            .scrollDismissesKeyboard(.interactively)
    }
}
