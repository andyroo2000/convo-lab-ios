import SwiftUI

struct JournalConflictSheet: View {
    let model: JournalEntryModel
    let preview: JournalDraft
    @Environment(\.dismiss) private var dismiss
    @State private var online: JournalEntry?
    @State private var checking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section("On this device") { Text(preview.body).textSelection(.enabled) }
                if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
                if let online {
                    Section("Online") { Text(online.body).textSelection(.enabled) }
                    Button("Keep both and open latest version") { choose(online, keepCopy: true) }
                    Button("Discard this device’s copy", role: .destructive) { choose(online, keepCopy: false) }
                } else if errorMessage == nil { ProgressView("Checking online version…") }
            }
            .disabled(checking)
            .interactiveDismissDisabled(checking)
            .navigationTitle("Compare writing")
            .toolbar { Button("Cancel", role: .cancel) { dismiss() }.disabled(checking) }
            .task {
                do { online = try await model.store.service.entry(preview.id) }
                catch { errorMessage = "Online version unavailable. Go back to save a separate copy." }
            }
        }
    }

    private func choose(_ entry: JournalEntry, keepCopy: Bool) {
        guard !checking else { return }
        checking = true
        Task {
            defer { checking = false }
            await confirm(entry, keepCopy: keepCopy)
        }
    }

    private func confirm(_ entry: JournalEntry, keepCopy: Bool) async {
        do {
            let latest = try await model.store.service.entry(preview.id)
            guard latest.version == entry.version else {
                online = latest
                errorMessage = "The online version changed. Review it again before choosing."
                return
            }
            try model.useOnline(latest, replacing: preview, keepCopy: keepCopy)
            dismiss()
            Task {
                do { try await model.refreshAnalysis() }
                catch { model.errorMessage = "Reopen this entry to load feedback." }
            }
        } catch { errorMessage = error.localizedDescription }
    }
}
