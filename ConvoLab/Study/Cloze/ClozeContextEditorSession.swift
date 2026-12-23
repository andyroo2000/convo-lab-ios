import Foundation

@MainActor
@Observable
final class ClozeContextEditorSession {
    let store: StudyStore
    let targetID: String
    let ownerID: Int
    let accountGeneration: Int
    let repository: ClozeContextRepository
    let storage: ClozeContextDraftStorage
    var workspace: ClozeContextWorkspace?
    var drafts: [ClozeContextLocalDraft] = []
    var selectedID: String?
    var busy = false
    var error: String?
    var generationStatus: String?
    var searchResults: [StudyCard] = []
    var needsDraftRecovery = false
    var previewTrackID: String?

    var selected: ClozeContextLocalDraft? { drafts.first { $0.context.id == selectedID } }
    var locked: Bool { busy || selected?.pendingChange != nil || selected?.generation != nil }

    init(store: StudyStore, targetID: String, root: URL? = nil) throws {
        try store.requirePersistentWrites()
        guard let ownerID = store.activeUserID, let token = store.api.accessToken else { throw CancellationError() }
        self.store = store
        self.targetID = targetID
        self.ownerID = ownerID
        accountGeneration = store.accountActivationGeneration
        repository = ClozeContextRepository(api: store.api, token: token)
        var storage = ClozeContextDraftStorage(userID: ownerID, targetID: targetID)
        if let root { storage.root = root }
        self.storage = storage
    }

    func ensureActive() throws {
        guard store.isCurrentActivation(ownerID, generation: accountGeneration), !Task.isCancelled else { throw CancellationError() }
    }

    func perform(_ operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { try ensureActive(); try await operation() }
        catch is CancellationError { return }
        catch { self.error = error.localizedDescription }
    }

    func load() async {
        await perform {
            do { drafts = try storage.load(); needsDraftRecovery = false }
            catch { needsDraftRecovery = true; throw error }
            let result = try await repository.workspace(targetID: targetID)
            try ensureActive()
            workspace = result
        }
    }

    func recoverDrafts() async {
        await perform {
            _ = try storage.preserveForRecovery()
            drafts = []
            selectedID = nil
            needsDraftRecovery = false
        }
    }

    func select(_ context: ClozeEditableContext) async {
        await perform {
            try await prepareExposure()
            try store.clozeStudy.outbox.recordAuthoringExposure(targetID: targetID)
            if shouldRefreshLocalCopy(context) {
                try persist(.init(context: context, content: context.draft ?? context.published ?? .init()))
            }
            selectedID = context.id
            generationStatus = nil
        }
    }

    // A review may have published a previously saved draft in the background.
    private func shouldRefreshLocalCopy(_ context: ClozeEditableContext) -> Bool {
        guard let local = drafts.first(where: { $0.context.id == context.id }) else { return true }
        return local.pendingChange == nil && local.generation == nil && local.context.editorVersion < context.editorVersion
            && local.content == (local.context.draft ?? local.context.published)
    }

    func add() async {
        let context = ClozeEditableContext(id: ClientIdentifier.ulid().lowercased(), targetId: targetID,
            revision: 0, editorVersion: 0, draft: .init(), published: nil)
        await select(context)
    }

    func edit(_ content: ClozeContextContent) {
        guard !locked, var draft = selected else { return }
        do {
            try ensureActive()
            draft.content = content
            try persist(draft)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func persist(_ draft: ClozeContextLocalDraft) throws {
        try ensureActive()
        try storage.save(draft)
        if let index = drafts.firstIndex(where: { $0.context.id == draft.context.id }) { drafts[index] = draft }
        else { drafts.append(draft) }
    }

    func prepareExposure() async throws {
        do { _ = try await store.clozeStudy.prepare(targetID: targetID) }
        catch let error as URLError where error.code == .notConnectedToInternet {
            throw ClozeContextEditorError.leaseUnavailable
        }
        try ensureActive()
    }

    func revealPreview() -> Bool {
        do {
            try ensureActive()
            try store.clozeStudy.outbox.recordAuthoringExposure(targetID: targetID)
            return true
        } catch ClozeProjectionError.unavailable {
            error = ClozeContextEditorError.leaseUnavailable.localizedDescription
            return false
        } catch { self.error = error.localizedDescription; return false }
    }

    func stopPreview(player: StudyAudioPlayer) {
        if let previewTrackID, player.isCurrent(previewTrackID) { player.stop() }
    }

    func search(_ query: String) async {
        await perform {
            let results = try await store.searchLearningPathSuccessors(matching: query)
            try ensureActive()
            // Showing matching source sentences is itself a targeted preview.
            try await prepareExposure()
            try store.clozeStudy.outbox.recordAuthoringExposure(targetID: targetID)
            searchResults = results
        }
    }

    func play(player: StudyAudioPlayer) async {
        await perform {
            guard let id = selected?.content.audioAssetID,
                  let remote = store.api.sameOriginResourceURL("/api/media-assets/\(id)/content") else { return }
            try await prepareExposure()
            await store.mediaCache.prepare(urls: [remote], category: "cloze-context-preview")
            try ensureActive()
            guard !player.isBlockedByLongFormAudio, let local = store.mediaCache.localURL(for: remote) else {
                throw ClozeReservePreparationError(message: "This sentence's audio is unavailable. Retry when connected.")
            }
            try store.clozeStudy.outbox.recordAuthoringExposure(targetID: targetID, audio: true)
            let trackID = "context-\(selectedID ?? "")-\(id)"
            previewTrackID = trackID
            player.play(url: local, trackID: trackID)
        }
    }
}

enum ClozeContextEditorError: LocalizedError {
    case sourceRevisionMissing, leaseUnavailable
    var errorDescription: String? {
        switch self {
        case .sourceRevisionMissing: "Refresh this source card before copying it; its current revision is unknown."
        case .leaseUnavailable: "Connect once to refresh this word's offline bundle, then resume editing. Your local draft is saved."
        }
    }
}
