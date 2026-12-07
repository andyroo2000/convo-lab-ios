import Foundation

extension ClozeContextEditorSession {
    func change(_ action: ClozeContextChange.Action) async {
        await perform {
            guard let draft = selected, draft.generation == nil else { return }
            guard draft.pendingChange == nil || draft.pendingChange?.action == action else { return }
            let input = draft.pendingChange ?? ClozeContextChange(action: action, expectedVersion: draft.context.editorVersion,
                content: action == .save ? draft.content : nil)
            try await send(input)
        }
    }

    func copy(_ source: StudyCard, audioMatches: Bool) async {
        await perform {
            guard let draft = selected, draft.pendingChange == nil, draft.generation == nil else { return }
            guard let revision = source.revision else { throw ClozeContextEditorError.sourceRevisionMissing }
            try await send(.init(action: .copy, expectedVersion: draft.context.editorVersion,
                sourceCardId: source.reviewCardID, sourceRevision: revision,
                sameSenseConfirmed: true, audioMatchesConfirmed: audioMatches))
        }
    }

    func send(_ input: ClozeContextChange) async throws {
        guard var draft = selected else { return }
        var input = input
        let alternatives = input.content?.acceptedAnswers?
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        input.content?.acceptedAnswers = alternatives
        draft.pendingChange = input
        try persist(draft)
        // The server may apply a publication even if its response is lost.
        if [.publish, .disable, .remove, .enable].contains(input.action) {
            try store.clozeStudy.outbox.update { snapshot in
                if let id = snapshot.leaseIDs[targetID] { snapshot.progress[id]?.requiresRefresh = true }
            }
        }
        do {
            let context = try await repository.change(targetID: targetID, contextID: draft.context.id, input: input)
            try ensureActive()
            try adopt(context)
        } catch {
            try ensureActive()
            if case let APIClientError.rejected(status, _) = error, [400, 403, 404, 409, 410, 422].contains(status) {
                draft.pendingChange = nil
                try persist(draft)
            }
            throw error
        }
    }

    func adopt(_ context: ClozeEditableContext, generation: ClozeGenerationInput? = nil) throws {
        if context.removedAt != nil {
            try storage.remove(contextID: context.id)
            drafts.removeAll { $0.context.id == context.id }
            if selectedID == context.id { selectedID = nil }
        } else {
            try persist(.init(context: context, content: context.draft ?? context.published ?? .init(), generation: generation))
        }
        replaceWorkspaceContext(context)
    }

    private func replaceWorkspaceContext(_ context: ClozeEditableContext) {
        guard let workspace else { return }
        var contexts = workspace.contexts
        if let index = contexts.firstIndex(where: { $0.id == context.id }) { contexts[index] = context }
        else { contexts.append(context) }
        self.workspace = .init(target: workspace.target, contexts: contexts)
    }

    /// Explicit user recovery: only this action replaces unsaved text with the server version.
    func reloadSelected() async {
        await perform {
            let result = try await repository.workspace(targetID: targetID)
            try ensureActive()
            guard let id = selectedID else { return }
            if let context = result.contexts.first(where: { $0.id == id }) {
                try adopt(context)
            } else if var draft = selected, draft.context.editorVersion == 0 {
                draft.pendingChange = nil
                draft.generation = nil
                try persist(draft)
            } else { throw APIClientError.invalidResponse }
            workspace = result
            generationStatus = nil
        }
    }
}
