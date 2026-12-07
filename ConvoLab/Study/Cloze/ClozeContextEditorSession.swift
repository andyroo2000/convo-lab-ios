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
            if !drafts.contains(where: { $0.context.id == context.id }) {
                try persist(.init(context: context, content: context.draft ?? context.published ?? .init()))
            }
            selectedID = context.id
            generationStatus = nil
        }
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
        drafts.removeAll { $0.context.id == draft.context.id }
        drafts.append(draft)
    }

    func prepareExposure() async throws {
        _ = try await store.clozeStudy.prepare(targetID: targetID)
        try ensureActive()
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
            player.play(url: local, trackID: "context-\(selectedID ?? "")-\(id)")
        }
    }
}
