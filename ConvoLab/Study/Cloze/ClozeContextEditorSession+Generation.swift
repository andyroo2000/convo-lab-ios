import Foundation

extension ClozeContextEditorSession {
    func generate(_ kind: ClozeContextGeneration.Kind) async {
        await perform {
            guard let draft = selected, draft.pendingChange == nil else { return }
            if draft.generation == nil {
                try await send(.init(action: .save, expectedVersion: draft.context.editorVersion, content: draft.content))
                guard var saved = selected else { return }
                saved.generation = .init(id: ClientIdentifier.ulid().lowercased(), expectedVersion: saved.context.editorVersion, kind: kind)
                try persist(saved)
            }
            guard let current = selected, let input = current.generation else { return }
            let result = try await repository.generate(targetID: targetID, contextID: current.context.id, input: input)
            try ensureActive()
            generationStatus = result.status
        }
    }

    func checkGeneration() async {
        await perform {
            guard let draft = selected, let request = draft.generation else { return }
            let result = try await repository.generation(targetID: targetID, contextID: draft.context.id, id: request.id)
            try ensureActive()
            guard result.generation.kind == request.kind, result.generation.expectedVersion == request.expectedVersion else {
                throw APIClientError.invalidResponse
            }
            generationStatus = result.generation.status
            if result.generation.isPending { return }
            guard ["ready", "failed", "stale"].contains(result.generation.status) else { throw APIClientError.invalidResponse }
            guard let context = result.context else { throw APIClientError.invalidResponse }
            try adopt(context)
            if result.generation.status != "ready" {
                error = result.generation.error ?? "The draft changed before generation completed. Check it and try again."
            }
        }
    }
}
