import SwiftUI

struct JournalEntryForm: View {
    let model: JournalEntryModel
    var onClose: (() -> Void)? = nil
    var showActions = true
    @State private var dismissedPrompt: String?

    private var exceedsLimit: Bool {
        (model.draft?.body.unicodeScalars.count ?? 0) > 20_000 || (model.draft?.title?.unicodeScalars.count ?? 0) > 255
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            JournalPaper(draft: model.draft, writing: true) {
                JournalWritingField(text: writingBinding(), label: "Journal entry", requestChoice: model.draft != nil)
            }
            if let draft = model.draft, draft.expectedVersion == 0, draft.body.isEmpty {
                Text("Drafts sync automatically. Submit sends writing for AI feedback. See Help in the Journal menu.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            JournalDraftSyncStatus(status: model.syncStatus)
            if let draft = model.draft, draft.expectedVersion == 0, draft.body.isEmpty, dismissedPrompt != draft.id {
                HStack {
                    Text("What did you do this morning?")
                    Spacer()
                    Button("Dismiss") { dismissedPrompt = draft.id }
                        .frame(minHeight: 44)
                        .accessibilityLabel("Dismiss writing idea")
                }.font(.subheadline)
            }
            if exceedsLimit {
                Text("Keep the entry within 20,000 characters. Your full text is saved on this device.")
                    .font(.footnote).foregroundStyle(.red)
            }
            if showActions { JournalDraftActions(model: model, onClose: onClose) }
        }
        .disabled(model.isBusy || model.store.busyEntryIDs.contains(model.id) || model.analysis?.status.isPending == true)
    }

    private func writingBinding() -> Binding<String> {
        Binding(get: { model.draft?.body ?? "" }, set: { value in model.change { $0.body = value } })
    }

}

struct JournalDraftSyncStatus: View {
    let status: String?

    var body: some View {
        ZStack(alignment: .leading) {
            // Measure the longest message at the current width and Dynamic Type size.
            Text("Not saved on this device").hidden().accessibilityHidden(true)
            if let status {
                Text(status).accessibilityIdentifier("JournalSyncStatus")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
