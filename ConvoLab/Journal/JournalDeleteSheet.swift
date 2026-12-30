import SwiftUI

struct JournalDeleteSheet: View {
    let entry: JournalDraft
    let store: JournalStore
    let onDeleted: () -> Void
    @AppStorage(JournalTypography.fontKey) private var font = JournalTypography.defaultFont
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var errorMessage: String?

    @State private var retry = 0
    @State private var conversation: JournalDeletionPreview?

    private var scope: String {
        if entry.expectedVersion == 0 { return "This removes the draft from this device. You can’t undo this action." }
        guard let conversation else { return "Check the latest conversation before deleting." }
        return "This removes the entry from all devices, including replies (\(conversation.replyCount)) and practice sessions (\(conversation.practiceCount)). You can’t undo this action."
    }

    var body: some View {
        JournalDialogSheet {
            Text("Delete this entry?").font(JournalDialogStyle.heading).accessibilityAddTraits(.isHeader)
            Text(scope)
            preview
            if let errorMessage { Text(errorMessage).foregroundStyle(JournalDialogStyle.destructive) }
            previewStatus
            JournalEntryDialogActions {
                Button("Keep entry", role: .cancel) { dismiss() }.buttonStyle(JournalDraftButtonStyle(sage: false))
                Button(busy ? "Deleting…" : "Delete entry", role: .destructive) {
                    Task { await deleteEntry() }
                }.buttonStyle(JournalDraftButtonStyle(destructive: true))
                    .disabled(entry.expectedVersion > 0 && conversation == nil)
            }
        }
        .task(id: "\(entry.id):\(retry)") {
            await loadPreview()
        }
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("JournalDeleteConfirmation")
    }

    @ViewBuilder private var previewStatus: some View {
        if entry.expectedVersion > 0 && conversation == nil {
            if errorMessage == nil {
                ProgressView("Checking conversation…")
            } else {
                Button("Check conversation again") { retry += 1 }
            }
        }
    }

    private func loadPreview() async {
        guard entry.expectedVersion > 0 else { return }
        errorMessage = nil
        do {
            let result = try await store.service.deletionPreview(entry)
            if !Task.isCancelled { conversation = result }
        } catch {
            if Task.isCancelled || error is CancellationError { return }
            if (error as? URLError)?.code == .cancelled { return }
            if case APIClientError.rejected(let status, _) = error, [404, 409].contains(status) {
                await store.loadMore(refresh: true)
                store.errorMessage = status == 404
                    ? "Entry unavailable online. Check Contents for any writing saved on this device."
                    : "The entry changed. Review the latest writing in Contents before deleting."
                dismiss()
                return
            }
            errorMessage = error.localizedDescription
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(entry.title ?? "Untitled entry").font(JournalTypography(font: font, size: 23).font)
            Text(JournalDates.display(entry.entryDate)).font(JournalDialogStyle.body).foregroundStyle(.secondary)
            Text(entry.body.isEmpty ? "Empty draft" : entry.body)
                .font(JournalTypography(font: font, size: 20).font).lineLimit(3)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(.white, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(JournalDialogStyle.border) }
    }

    private func deleteEntry() async {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            try await store.delete(entry, revision: conversation?.revision)
            dismiss()
            onDeleted()
        } catch let recovery as JournalDeviceRecovery {
            store.errorMessage = recovery.localizedDescription
            dismiss()
            onDeleted()
        } catch {
            if case APIClientError.rejected(status: 409, message: _) = error {
                conversation = nil
                await store.loadMore(refresh: true)
            }
            errorMessage = error.localizedDescription
            // The row can disappear after a server delete, before device cleanup fails.
            store.errorMessage = error.localizedDescription
        }
    }
}
