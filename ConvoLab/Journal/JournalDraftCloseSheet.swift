import SwiftUI

struct JournalDraftCloseSheet: View {
    let model: JournalEntryModel
    let closeEntry: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var avatar: String?
    @State private var busy = false
    @State private var error: String?
    @State private var visible = true
    @State private var deleting: JournalDraft?

    var body: some View {
        JournalDialogSheet {
            HStack(spacing: 12) {
                JournalAvatar(url: avatar).frame(width: 56, height: 56).clipShape(Circle()).accessibilityLabel("Your tutor")
                JournalDialogHeading(title: "Keep this draft?", closeLabel: "Keep writing") { dismiss() }
            }
            Text("Your writing is saved automatically. You can come back and finish it later.")
                .font(.custom("CrimsonPro-Regular", size: 20, relativeTo: .body)).multilineTextAlignment(.leading)
            Button("Keep draft & close") { keepDraft() }.buttonStyle(JournalDraftButtonStyle())
            Button("Delete draft", role: .destructive) {
                // change() persists synchronously. A failed write must never replace a newer device draft.
                guard model.canPreviewDeletion else {
                    error = "Copy your unsaved writing before closing. The device copy could not be updated."
                    return
                }
                deleting = model.draft
            }.buttonStyle(JournalDraftButtonStyle(sage: false, destructive: true))
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red).font(.footnote) }
        }.disabled(busy).interactiveDismissDisabled(busy)
            .sheet(item: $deleting) { preview in
                JournalDeleteSheet(entry: preview, store: model.store) {
                    dismiss()
                    closeEntry()
                }
            }
            .onAppear { visible = true }
            .onDisappear { visible = false }
            .task {
                guard let preferences = try? await model.store.service.tutorPreferences() else { return }
                avatar = preferences.tutors.first(where: { $0.id == preferences.selectedId })?.avatarUrl
            }
    }

    private func keepDraft() {
        guard !busy else { return }
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            guard await model.save(submit: false) || model.canKeepOffline else {
                error = "Your writing remains on this device. " + (model.errorMessage ?? "The draft could not be saved online. Try again.")
                return
            }
            guard visible else { return }
            dismiss()
            closeEntry()
        }
    }
}

struct JournalDraftButtonStyle: ButtonStyle {
    var sage = true
    var destructive = false
    @Environment(\.isEnabled) private var isEnabled

    private var foreground: Color {
        if destructive { return sage ? JournalDialogStyle.paper : JournalDialogStyle.destructive }
        return sage ? JournalDialogStyle.paper : JournalDialogStyle.green
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(JournalDialogStyle.body)
            .foregroundStyle(foreground)
            .padding(.horizontal, 18).padding(.vertical, 10).frame(minHeight: 44)
            .background(sage ? (destructive ? JournalDialogStyle.destructive : JournalDialogStyle.green) : JournalDialogStyle.paper, in: Capsule())
            .overlay(Capsule().stroke(destructive ? JournalDialogStyle.destructive.opacity(0.4) : JournalDialogStyle.green.opacity(0.5)))
            .opacity(isEnabled ? (configuration.isPressed ? 0.65 : 1) : 0.4)
    }
}
