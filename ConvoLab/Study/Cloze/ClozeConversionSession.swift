import Foundation

@MainActor
@Observable
final class ClozeConversionSession {
    let store: StudyStore
    let ownerID: Int
    let accountGeneration: Int
    let repository: ClozeConversionRepository
    let storage: ClozeConversionStorage
    var choices = ClozeConversionChoices()
    var pending: ClozePendingConversion?
    var plan: ClozeConversionPlan?
    var completedTargetID: String?
    var results: [StudyCard] = []
    var nextCursor: String?
    var searchQuery = ""
    var busy = false
    var error: String?
    var needsRecovery = false
    var previewTrackID: String?

    init(store: StudyStore, root: URL? = nil) throws {
        try store.requirePersistentWrites()
        guard let ownerID = store.activeUserID, store.api.accessToken != nil else { throw CancellationError() }
        self.store = store
        self.ownerID = ownerID
        accountGeneration = store.accountActivationGeneration
        repository = .init(api: store.api)
        var storage = ClozeConversionStorage(ownerID: ownerID)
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
            do { pending = try storage.load().first; needsRecovery = false }
            catch { needsRecovery = true; throw error }
        }
    }

    func search(_ query: String, more: Bool = false) async {
        await perform {
            let response = try await repository.search(query, cursor: more ? nextCursor : nil)
            try ensureActive()
            let eligible = response.items.filter { $0.clozeTargetId == nil && ["cloze", "recognition"].contains($0.cardType) }
            results = more ? StudyCardCatalogRepository.appendingUniqueCards(eligible, to: results) : eligible
            searchQuery = query
            nextCursor = response.nextCursor
        }
    }

    func start() async {
        await perform {
            guard pending == nil else { throw ClozeProjectionError.pendingReviews }
            let saved = ClozePendingConversion(id: ClientIdentifier.ulid().lowercased(), definition: try choices.definition(), sourceCards: choices.cards)
            try storage.save(saved)
            pending = saved
            try await fetchPreview(saved)
        }
    }

    func retry() async {
        await perform {
            guard let pending else { return }
            if pending.receipt != nil { try await submit(pending) }
            else { try await fetchPreview(pending) }
        }
    }

    private func fetchPreview(_ saved: ClozePendingConversion) async throws {
        let result = try await repository.preview(saved)
        try ensureActive()
        plan = result
    }

    func apply() async {
        await perform {
            guard var saved = pending, plan != nil else { return }
            saved.receipt = .init(previewId: ClientIdentifier.ulid().lowercased(), previewedAt: ISO8601Milliseconds.string(from: .now))
            try storage.save(saved)
            pending = saved
            plan = nil
            try await submit(saved)
        }
    }

    private func submit(_ saved: ClozePendingConversion) async throws {
        let target = try await applyTarget(saved)
        try ensureActive()
        // Pull the conversion's canonical card membership before releasing the durable receipt.
        try await store.pullCardChangesForProgressionRevalidation(userID: ownerID, activationGeneration: accountGeneration)
        try ensureActive()
        try verifyDownloadedCards(saved.sourceCards, targetID: target.id)
        try storage.remove(saved.id, applied: true)
        pending = nil
        completedTargetID = target.id
        await store.refreshOverview()
    }

    func verifyDownloadedCards(_ sources: [StudyCard], targetID: String) throws {
        for source in sources {
            // A tombstoned or uncached source cannot be reviewed locally. Only
            // a still-cached old membership needs another canonical download.
            guard let current = try store.currentLocalCardIfPresent(for: source) else { continue }
            guard current.clozeTargetId == targetID else {
                throw ClozeConversionError(message: "Conversion succeeded. Retry to finish downloading the updated cards.")
            }
        }
    }

    private func applyTarget(_ saved: ClozePendingConversion) async throws -> ClozeTarget {
        do { return try await repository.apply(saved) }
        catch let error as APIClientError {
            if case let .rejected(status, _) = error, [409, 422].contains(status) {
                try ensureActive()
                let current = try await repository.preview(saved)
                try ensureActive()
                if current.appliedAt != nil {
                    let target = try await repository.appliedTarget(saved.definition.targetId)
                    try ensureActive()
                    if let target { return target }
                }
                var rejected = saved
                rejected.rejected = true
                try storage.save(rejected)
                pending = rejected
            }
            throw error
        }
    }

    func reset() async {
        await perform {
            if let pending { try storage.remove(pending.id) }
            pending = try storage.load().first
            plan = nil
            choices.confirmed = false
        }
    }

    func recover() async {
        await perform {
            _ = try storage.preserveForRecovery()
            pending = nil
            plan = nil
            needsRecovery = false
        }
    }
}
