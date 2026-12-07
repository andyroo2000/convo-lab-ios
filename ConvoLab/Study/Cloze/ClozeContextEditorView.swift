import SwiftUI

struct ClozeContextEditorView: View {
    let store: StudyStore
    let player: StudyAudioPlayer
    let targetID: String
    @State private var session: ClozeContextEditorSession?
    @State private var openingError: String?
    @State private var confirmsReload = false
    @State private var confirmsRecovery = false

    var body: some View {
        Form {
            if let session {
                contextList(session)
                if let draft = session.selected {
                    ClozeContextFields(session: session, content: draft.content)
                        .id(draft.context.id).disabled(session.locked)
                    actions(session, draft)
                    ClozeContextPreviewView(content: draft.content, store: store,
                        play: { Task { await session.play(player: player) } }, reveal: session.revealPreview)
                        .id("preview-\(draft.context.id)").disabled(session.busy)
                    ClozeContextSourcePicker(session: session)
                }
                if session.busy { ProgressView() }
                if let error = session.error { Text(error).foregroundStyle(.red) }
                if session.needsDraftRecovery {
                    Button("Recover local drafts…") { confirmsRecovery = true }
                }
                if session.workspace == nil {
                    Button("Retry loading contexts") { Task { await session.load() } }
                }
            } else if let openingError {
                Text(openingError).foregroundStyle(.red)
            } else { ProgressView("Loading contexts…") }
        }
        .navigationTitle("Contexts")
        .task(id: store.accountActivationGeneration) { await open() }
        .task(id: session?.selected?.generation?.id) { await pollGeneration() }
        .onDisappear { session?.stopPreview(player: player); Task { try? await store.flushClozeReviews() } }
        .confirmationDialog("Replace this local draft with the server version?", isPresented: $confirmsReload, titleVisibility: .visible) {
            Button("Reload server version", role: .destructive) { Task { await session?.reloadSelected() } }
        } message: { Text("Unsaved local text will be replaced. Use this after a conflicting edit or a lost response.") }
        .confirmationDialog("Preserve damaged drafts and start a new local file?", isPresented: $confirmsRecovery, titleVisibility: .visible) {
            Button("Preserve and reset local drafts", role: .destructive) { Task { await session?.recoverDrafts() } }
        } message: { Text("The original file will be kept for recovery. Unsynced draft requests need manual recovery from that copy. Your published examples and server drafts stay intact.") }
    }

    private func contextList(_ session: ClozeContextEditorSession) -> some View {
        Section {
            if let target = session.workspace?.target { Text("\(target.label) — \(target.sense)").font(.headline) }
            Text("Several sentences, one production schedule. Drafts are saved on this device as you edit.")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(Array(contexts(session).enumerated()), id: \.element.id) { index, context in
                Button("Example \(index + 1)\(context.disabledAt == nil ? "" : " · inactive")") {
                    Task { session.stopPreview(player: player); await session.select(context) }
                }
                .accessibilityAddTraits(session.selectedID == context.id ? .isSelected : [])
            }
            Button("Add context", systemImage: "plus") { Task { session.stopPreview(player: player); await session.add() } }
        }.disabled(session.busy)
    }

    private func contexts(_ session: ClozeContextEditorSession) -> [ClozeEditableContext] {
        let saved = session.workspace?.contexts ?? []
        let ids = Set(saved.map(\.id))
        return (saved + session.drafts.map(\.context).filter { !ids.contains($0.id) }).filter { $0.removedAt == nil }
    }

    private func actions(_ session: ClozeContextEditorSession, _ draft: ClozeContextLocalDraft) -> some View {
        Section("Save and publish") {
            if let pending = draft.pendingChange {
                Button("Retry \(pending.action.rawValue)") { Task { await session.change(pending.action) } }
            } else if let job = draft.generation {
                Text("Generation: \(session.generationStatus ?? "waiting to resume")").font(.caption)
                Button("Retry generation request") { Task { await session.generate(job.kind) } }
                Button("Check generation") { Task { await session.checkGeneration() } }
            } else {
                Button("Save draft to ConvoLab") { Task { await session.change(.save) } }
                Button("Generate furigana") { Task { await session.generate(.reading) } }
                Button("Generate sentence audio") { Task { await session.generate(.speech) } }
                if draft.context.editorVersion > 0 {
                    Button("Publish context") { Task { await session.change(.publish) } }
                        .disabled(draft.content != draft.context.draft)
                    if draft.content.sourceCardID != nil {
                        ClozeSourceRetirementView(editor: session)
                            .id("retire-\(draft.context.id)-\(draft.context.editorVersion)")
                            .disabled(draft.content != draft.context.draft)
                    }
                    if draft.context.revision > 0 {
                        Button(draft.context.disabledAt == nil ? "Disable context" : "Re-enable context") {
                            Task { await session.change(draft.context.disabledAt == nil ? .disable : .enable) }
                        }
                    }
                    Button("Remove context", role: .destructive) { Task { await session.change(.remove) } }
                }
            }
            Button("Reload server version…") { confirmsReload = true }
        }.disabled(session.busy)
    }

    private func open() async {
        session = nil
        do {
            let editor = try ClozeContextEditorSession(store: store, targetID: targetID)
            session = editor
            await editor.load()
        } catch { openingError = error.localizedDescription }
    }

    private func pollGeneration() async {
        while let session, session.selected?.generation != nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(1500))
            if Task.isCancelled { return }
            await session.checkGeneration()
            if session.error != nil { return }
        }
    }
}
