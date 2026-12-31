import SwiftUI

struct JournalFinalEditor: View {
    let document: JournalDocumentModel
    let paperReply: Bool
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var edit: JournalFinalEdit

    init(document: JournalDocumentModel, analysis: JournalAnalysis, paperReply: Bool, close: @escaping () -> Void) {
        self.document = document; self.paperReply = paperReply; self.close = close
        _edit = State(initialValue: JournalFinalEdit(analysis: analysis, entry: document.entry))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(edit.notice).font(.footnote).foregroundStyle(.secondary)
            JournalPaper(draft: document.entry.draft, reply: paperReply) {
                if edit.stale {
                    Text(edit.text).textSelection(.enabled)
                        .accessibilityLabel("Recovered Final text")
                        .accessibilityValue(edit.text)
                } else {
                    JournalWritingField(text: $edit.text, label: "Final text", minimumLines: 3, autofocus: true)
                        .disabled(document.disabled)
                }
            }
            if let message = document.errorMessage {
                Text(message).font(.footnote).foregroundStyle(.red)
                Text("Your edits are still here. If this entry changed elsewhere, copy your text before canceling and reopening it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Spacer(minLength: 0)
                Button("Cancel") { edit.finish(document); close() }.buttonStyle(JournalDraftButtonStyle(sage: false))
                Button("Save changes") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    Task { if await edit.save(document) { close() } }
                }
                    .buttonStyle(JournalDraftButtonStyle()).disabled(!edit.canSave)
            }.disabled(document.disabled)
            if edit.text.utf16.count > 30_000 { Text("Keep your final text under 30,000 characters.").foregroundStyle(.red) }
        }
        .onDisappear { edit.flush() }
        .onChange(of: phase) { if phase != .active { edit.flush() } }
    }
}

@MainActor
@Observable
final class JournalFinalEdit {
    nonisolated deinit {}
    var text: String { didSet { scheduleWrite() } }
    private var pending: Task<Void, Never>?
    private func scheduleWrite() {
        guard file != nil, !stale else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            if !Task.isCancelled { self?.flush() }
        }
    }
    func flush() {
        guard let pending else { return }
        pending.cancel()
        self.pending = nil
        preserve()
    }
    func finish(_ document: JournalDocumentModel) {
        pending?.cancel()
        pending = nil
        if !clear() { document.entry.errorMessage = "A previous Final edit may still be stored on this device." }
    }
    private var file: URL?
    private(set) var stale = false
    private var failed = false
    private var recovered = false
    var notice: String {
        if failed { return "Device storage unavailable. Copy your writing before leaving." }
        if stale { return "Final changed online. Select and copy your recovered writing before Cancel discards it." }
        if revision == nil { return "Saving is unavailable. Copy your writing before leaving." }
        if recovered { return "Recovered an unfinished edit. Cancel discards it." }
        return "Unfinished edits stay on this device. Cancel discards them."
    }
    private let original: String
    private let analysisID: String
    private let revision: Int?
    var canSave: Bool { !stale && revision != nil && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf16.count <= 30_000 }

    init(analysis: JournalAnalysis, entry: JournalEntryModel? = nil) {
        original = analysis.correctedText ?? ""
        text = original
        analysisID = analysis.id
        revision = analysis.replyRevision
        if let entry { restore(entry) }
    }

    private func restore(_ entry: JournalEntryModel) {
        let root = entry.draft?.rootEntryId ?? entry.id
        guard ClientIdentifier.isULID(root), ClientIdentifier.isULID(entry.id) else { failed = true; return }
        let url = entry.store.storage.directory.appending(path: "answers/\(root.lowercased())/final-\(entry.id.lowercased()).json")
        guard FileManager.default.fileExists(atPath: url.path) else { file = url; return }
        do {
            let saved = try JSONDecoder().decode(JournalCorrectedPayload.self, from: Data(contentsOf: url))
            stale = saved.analysisId != analysisID || saved.expectedRevision != revision
            text = saved.text
            recovered = true
            file = url
        } catch { failed = true }
    }

    private func preserve() {
        guard let file, let revision, !stale else { return }
        if text == original { _ = clear(); return }
        do {
            let payload = JournalCorrectedPayload(analysisId: analysisID, expectedRevision: revision, text: text)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(payload).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            failed = false
        } catch { failed = true }
    }

    func clear() -> Bool {
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return true }
        do { try FileManager.default.removeItem(at: file); return true }
        catch { failed = true; return false }
    }

    func save(_ document: JournalDocumentModel) async -> Bool {
        guard canSave, let revision, !document.disabled else { return false }
        flush()
        if text == original { finish(document); return true }
        // Keep the opening revision even if a failed save refreshes the surrounding entry.
        guard await document.save(.init(analysisId: analysisID, expectedRevision: revision, text: text)) else { return false }
        finish(document)
        return true
    }
}
