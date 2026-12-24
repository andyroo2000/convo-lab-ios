import Foundation

@MainActor
final class StudySyncCoordinator {
    struct PublishedCards: Equatable {
        var session: [StudyCard]
        var library: [StudyCard]
        var catalog: [StudyCard]
    }

    typealias PageChanges = CardSyncFeedRepository.CommittedPageChanges
    typealias PullResult = CardSyncFeedRepository.PullResult

    private let activateOperation: (Int) -> Void
    private let deactivateOperation: () -> Void
    private let pullChangesOperation: @MainActor (
        _ onPageCommitted: @escaping @MainActor (PageChanges) -> Void
    ) async throws -> PullResult
    private struct PullWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }
    private var pullIsInProgress = false
    private var pullWaiters: [PullWaiter] = []

    convenience init(repository: CardSyncFeedRepository) {
        self.init(
            activate: repository.activate(userID:),
            deactivate: repository.deactivate,
            pullChanges: { onPageCommitted in
                try await repository.pullChanges(onPageCommitted: onPageCommitted)
            }
        )
    }

    init(
        activate: @escaping (Int) -> Void,
        deactivate: @escaping () -> Void,
        pullChanges: @escaping @MainActor (
            _ onPageCommitted: @escaping @MainActor (PageChanges) -> Void
        ) async throws -> PullResult
    ) {
        activateOperation = activate
        deactivateOperation = deactivate
        pullChangesOperation = pullChanges
    }

    func activate(userID: Int) {
        activateOperation(userID)
    }

    func deactivate() {
        deactivateOperation()
    }

    func pullChanges(
        currentPublishedCards: @escaping (_ updatedIdentifiers: Set<String>) -> PublishedCards,
        publish: @escaping (PublishedCards) -> Void,
        reloadAfterCheckpointReset: () -> Void
    ) async throws -> PullResult {
        try await acquirePullPermit()
        defer { releasePullPermit() }

        var sessionReconciler = StudyPublishedCardReconciler()
        var libraryReconciler = StudyPublishedCardReconciler()
        var catalogReconciler = StudyPublishedCardReconciler()
        var updated = Set<String>()
        let onPageCommitted: @MainActor (PageChanges) -> Void = { changes in
            updated.formUnion(changes.updatedCardIdentifiers)
            // Ordinary updates are already persisted. Only removals and restorations
            // need to change the visible collections before the pull finishes.
            guard !changes.deletedCardIdentifiers.isEmpty || !changes.restoredCards.isEmpty else { return }
            var published = currentPublishedCards([])
            // A frozen lesson ignores ordinary session refreshes, but committed
            // tombstones must still disappear so review staging cannot recreate them.
            sessionReconciler.apply(changes, to: &published.session)
            libraryReconciler.apply(changes, to: &published.library)
            catalogReconciler.apply(changes, to: &published.catalog)
            publish(published)
        }

        let result: PullResult
        do {
            result = try await pullChangesOperation(onPageCommitted)
        } catch {
            // Earlier pages are durable even when a later page fails.
            if !updated.isEmpty { publish(currentPublishedCards(updated)) }
            throw error
        }
        switch result {
        case let .completed(deletedCardIdentifiers):
            prune(
                deletedCardIdentifiers,
                cards: currentPublishedCards(updated),
                publish: publish
            )
        case let .checkpointReset(deletedCardIdentifiers):
            // Reload the reset replica first, then drop even frozen lesson
            // snapshots that could otherwise recreate deliberately purged rows.
            reloadAfterCheckpointReset()
            prune(
                deletedCardIdentifiers,
                cards: currentPublishedCards([]),
                publish: publish
            )
        case .discardedStaleResponse:
            break
        }
        return result
    }

    private func acquirePullPermit() async throws {
        try Task.checkCancellation()
        if !pullIsInProgress {
            pullIsInProgress = true
            return
        }
        let waiterID = UUID()
        let acquired = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    pullWaiters.append(PullWaiter(
                        id: waiterID,
                        continuation: continuation
                    ))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelPullWaiter(id: waiterID)
            }
        }
        guard acquired else { throw CancellationError() }
        if Task.isCancelled {
            releasePullPermit()
            throw CancellationError()
        }
    }

    private func cancelPullWaiter(id: UUID) {
        guard let index = pullWaiters.firstIndex(where: { $0.id == id }) else {
            return
        }
        pullWaiters.remove(at: index).continuation.resume(returning: false)
    }

    private func releasePullPermit() {
        guard !pullWaiters.isEmpty else {
            pullIsInProgress = false
            return
        }
        pullWaiters.removeFirst().continuation.resume(returning: true)
    }

    private func prune(
        _ identifiers: Set<String>,
        cards: PublishedCards,
        publish: (PublishedCards) -> Void
    ) {
        var published = cards
        guard !identifiers.isEmpty else {
            publish(published)
            return
        }
        StudyPublishedCardReconciler.prune(
            &published.session,
            matching: identifiers
        )
        StudyPublishedCardReconciler.prune(
            &published.library,
            matching: identifiers
        )
        StudyPublishedCardReconciler.prune(
            &published.catalog,
            matching: identifiers
        )
        publish(published)
    }
}
