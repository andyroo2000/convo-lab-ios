import SwiftUI

struct ClozeReviewContextForm: View {
    let prompt: ClozeFrozenPrompt
    let store: StudyStore
    let player: StudyAudioPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var editor: ClozeContextEditorSession?
    @State private var content = ClozeContextContent()
    @State private var sentence = ""
    @State private var failure: String?
    @State private var working = false
    @State private var playback: Task<Void, Never>?
    @State private var confirmingReload = false
    @State private var loadID = 0

    private var hasQueuedEdit: Bool {
        store.clozeStudy.outbox.state.edits.contains { $0.attemptID == prompt.event.attemptId }
    }

    private var prepared: ClozeContextContent? {
        guard var edited = content.replacingSentence(sentence) else { return nil }
        let original = editor?.selected?.content
        if edited.sentence != original?.sentence || edited.voiceID != original?.voiceID ||
            edited.pronunciation != original?.pronunciation {
            edited.audioAssetID = nil
            edited.audioText = nil
        }
        return edited
    }

    private var problem: String? {
        guard let prepared else { return "Put brackets around one answer." }
        return prepared.reviewValidationError
    }

    var body: some View {
        Form {
            if let editor, editor.selected != nil {
                fields.disabled(editor.locked)
                audio(editor)
                if let problem { Text(problem).font(.callout) }
                Text("Changes apply after this review syncs.").font(.footnote)
            } else if !working {
                Button("Retry") { loadID += 1 }
            }
            if working { ProgressView() }
            if let message = editor?.error ?? failure {
                Text(message).foregroundStyle(.red)
                if editor != nil { Button("Reload example…") { confirmingReload = true } }
            }
        }
        .disabled(working)
        .navigationTitle("Edit card")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }.disabled(working && editor != nil)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(working || problem != nil || editor?.locked != false)
            }
        }
        .interactiveDismissDisabled(working && editor != nil)
        .task(id: loadID) { await load() }
        .onDisappear { stopPlayback() }
        .onChange(of: prepared?.audioAssetID) { _, _ in stopPlayback() }
        .confirmationDialog("Replace unsaved changes with the server copy?", isPresented: $confirmingReload,
                            titleVisibility: .visible) {
            Button("Reload example", role: .destructive) { retryDraft(reload: true) }
        }
    }

    private var fields: some View {
        Section {
            field("Sentence", placeholder: "Put brackets around one answer", text: $sentence, id: "card-editor-sentence")
                .disabled(hasQueuedEdit)
            field("Hint", placeholder: "Optional", text: text(\.cue), id: "card-editor-hint")
            field("Reading", placeholder: "Sentence with furigana", text: text(\.reading), id: "card-editor-reading")
            field("Meaning", placeholder: "Translation", text: text(\.translation), id: "card-editor-answer-meaning")
        }
    }

    private func field(_ title: String, placeholder: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.medium))
            TextField(placeholder, text: text, axis: .vertical)
                .lineLimit(1...6)
                .accessibilityIdentifier(id)
        }
    }

    private func audio(_ editor: ClozeContextEditorSession) -> some View {
        Section("Sentence audio") {
            Picker("Voice", selection: text(\.voiceID)) {
                Text("Default voice").tag("")
                ForEach(StudyAnswerVoice.japanese) { voice in Text(voice.pickerLabel).tag(voice.id) }
            }.disabled(editor.locked || hasQueuedEdit)
            if editor.selected?.pendingChange != nil {
                Button("Retry draft save") { retryDraft(reload: false) }
            } else if hasQueuedEdit {
                Text("Finish this review and sync before changing the sentence or generating new audio.").font(.footnote)
            } else if let input = editor.selected?.generation {
                Button("Retry generation") { generate(input.kind, editor) }
            } else {
                Button("Generate reading") { generate(.reading, editor) }.disabled(editor.locked || prepared == nil)
                Button("Generate audio") { generate(.speech, editor) }.disabled(editor.locked || prepared == nil)
            }
            if let asset = prepared?.audioAssetID {
                Button("Play audio", systemImage: "speaker.wave.2") {
                    stopPlayback()
                    playback = Task { await play(asset, editor) }
                }
            }
        }
    }

    private func retryDraft(reload: Bool) {
        guard let editor, !working else { return }
        working = true
        failure = nil
        Task {
            defer { working = false }
            if reload { await editor.reloadSelected() } else { await editor.change(.save) }
            guard editor.error == nil else { return }
            self.editor = nil
            loadID += 1
        }
    }

    private func text(_ key: WritableKeyPath<ClozeContextContent, String?>) -> Binding<String> {
        Binding(get: { content[keyPath: key] ?? "" }, set: { content[keyPath: key] = $0.isEmpty ? nil : $0 })
    }

    private func load() async {
        working = true
        failure = nil
        defer { working = false }
        do {
            let session = try ClozeContextEditorSession(store: store, targetID: prompt.targetID)
            do { content = try await session.openReview(prompt) }
            catch { failure = session.error ?? error.localizedDescription; return }
            sentence = content.reviewSentence
            editor = session
        } catch { failure = error.localizedDescription }
    }

    private func save() async {
        guard let editor, let prepared, !working else { return }
        working = true
        defer { working = false }
        do {
            try await editor.saveReview(prepared, prompt: prompt)
            dismiss()
        } catch { failure = error.localizedDescription }
    }

    private func generate(_ kind: ClozeContextGeneration.Kind, _ editor: ClozeContextEditorSession) {
        guard let prepared, !working, !hasQueuedEdit else { return }
        stopPlayback()
        if !editor.locked { editor.edit(prepared) }
        guard editor.selected?.content == prepared else { return }
        working = true
        failure = nil
        Task {
            defer { working = false }
            await editor.generate(kind)
            for _ in 0..<12 {
                guard editor.error == nil, editor.selected?.generation != nil, !Task.isCancelled else { break }
                try? await Task.sleep(for: .milliseconds(1500))
                await editor.checkGeneration()
            }
            if let current = editor.selected?.content {
                content = current
                sentence = current.reviewSentence
            }
        }
    }

    private func stopPlayback() {
        playback?.cancel()
        playback = nil
        player.stop()
    }

    private func play(_ asset: String, _ editor: ClozeContextEditorSession) async {
        guard let remote = store.api.sameOriginResourceURL("/api/media-assets/\(asset)/content") else { return }
        await store.mediaCache.prepare(urls: [remote], category: "cloze-context-preview")
        guard !Task.isCancelled, (try? editor.ensureActive()) != nil, prepared?.audioAssetID == asset else { return }
        guard !player.isBlockedByLongFormAudio, let local = store.mediaCache.localURL(for: remote) else {
            failure = "Audio unavailable. Try again when connected."
            return
        }
        player.play(url: local, trackID: "review-edit-\(asset)")
    }
}
