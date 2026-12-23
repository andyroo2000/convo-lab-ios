import SwiftUI

struct ClozeReviewEditButton: View {
    let session: ClozeReviewSession
    let store: StudyStore
    let player: StudyAudioPlayer
    var presented: Binding<Bool>?
    var editingChanged: (Bool) -> Void = { _ in }
    @State private var editing = false

    private var presentation: Binding<Bool> { presented ?? $editing }

    var body: some View {
        Button { presentation.wrappedValue = true } label: {
            Image(systemName: "pencil").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Edit card")
        .accessibilityIdentifier("StudyAnswerEditButton")
        .onChange(of: presentation.wrappedValue) { _, visible in
            player.stop()
            editingChanged(visible)
        }
        .sheet(isPresented: presentation) {
            if let prompt = session.prompt, session.revealed {
                NavigationStack {
                    if prompt.event.contextId != nil {
                        ClozeReviewContextForm(prompt: prompt, store: store, player: player)
                    } else {
                        ClozeSiblingForm(prompt: prompt, store: store)
                    }
                }
                .id(prompt.event.id)
            }
        }
    }
}

private struct ClozeSiblingForm: View {
    let prompt: ClozeFrozenPrompt
    let store: StudyStore
    let kind: StudyCardCreationKind
    @State private var draft: StudyCardDraft
    @State private var inputs: CardEditorInputs
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(prompt: ClozeFrozenPrompt, store: StudyStore) {
        self.prompt = prompt
        self.store = store
        let card = store.clozeStudy.outbox.siblingForEditing(prompt)
        let original = StudyCardDraft(card: card, defaultAnswerAudioVoiceID: store.capabilities.cardAuthoring.defaultAnswerAudioVoiceId)
        kind = StudyCardCreationKind.practice(for: original)
        _draft = State(initialValue: original)
        _inputs = State(initialValue: CardEditorInputs(draft: original, kind: kind))
    }

    private var prepared: StudyCardDraft { inputs.prepared(draft, kind: kind) }

    var body: some View {
        Form {
            CardEditorFieldSections(draft: $draft, inputs: $inputs, kind: kind)
            Text("Changes apply after this review syncs.").font(.footnote)
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Edit card")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(!prepared.isValid)
            }
        }
    }

    private func save() {
        do {
            try store.requirePersistentWrites()
            try store.clozeStudy.outbox.queueSiblingEdit(prepared, for: prompt)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
