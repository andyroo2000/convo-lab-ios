import Foundation

@MainActor
@Observable
final class ClozeOfflineOutbox {
    private let api: APIClient
    private let storageRoot: URL
    private var storage: ClozeLocalStorage?
    @ObservationIgnored private var cachedLeases: [String: ClozePreparedLease] = [:]
    private var generation = 0
    private var flushTask: Task<Void, Error>?
    private(set) var state = ClozeLocalSnapshot()
    private(set) var activeUserID: Int?

    var pendingTargetIDs: Set<String> {
        Set(state.pending.map(\.targetID)).union(state.playbacks.map(\.targetID)).union(state.reports.map(\.targetID)).union(state.undos.map(\.targetID))
    }

    var syncTargetIDs: Set<String> {
        pendingTargetIDs.union(state.edits.map(\.targetID))
    }

    init(api: APIClient, root: URL = URL.applicationSupportDirectory.appending(path: "RotatingCloze")) {
        self.api = api
        storageRoot = root
    }

    func activate(userID: Int) throws {
        guard activeUserID != userID else { return }
        deactivate()
        let candidate = ClozeLocalStorage(userID: userID, root: storageRoot)
        let restored = try candidate.load()
        storage = candidate
        state = restored
        activeUserID = userID
    }

    func deactivate() {
        generation += 1
        flushTask?.cancel()
        flushTask = nil
        storage = nil
        cachedLeases = [:]
        state = ClozeLocalSnapshot()
        activeUserID = nil
    }

    /// Commit durable state before publishing a new prompt, reveal, or grade to the view.
    func update(_ edit: (inout ClozeLocalSnapshot) throws -> Void) throws {
        guard let storage, activeUserID != nil else { throw CancellationError() }
        var next = state
        try edit(&next)
        try ClozePendingIdentity.validate(next.pending, replacing: state.pending)
        try ClozePendingIdentity.validatePlaybacks(next.playbacks, replacing: state.playbacks)
        try ClozePendingIdentity.validateReports(next.reports, replacing: state.reports)
        try ClozePendingUndo.validate(next.undos, replacing: state.undos)
        ClozeLocalRetention.trimOutcomes(&next)
        try storage.save(next)
        state = next
    }

    func cache(_ lease: ClozePreparedLease) throws {
        guard let storage else { throw CancellationError() }
        let targetID = lease.snapshot.target.id
        if state.leaseIDs[targetID] != lease.id && hasUnfinishedWork(targetID: targetID) {
            throw ClozeProjectionError.pendingReviews
        }
        try storage.bundles.store(lease)
        try update {
            $0.leaseIDs[lease.snapshot.target.id] = lease.id
            let retained = ClozeLocalRetention.referencedLeases($0)
            $0.progress = $0.progress.filter { retained.contains($0.key) }
            $0.introductionRequests = $0.introductionRequests.filter {
                retained.contains(String($0.key.prefix(while: { $0 != ":" })))
            }
        }
        cachedLeases[lease.id] = lease
        let retained = ClozeLocalRetention.referencedLeases(state)
        cachedLeases = cachedLeases.filter { retained.contains($0.key) }
        // Pending attempts retain their original lease even after a target is refreshed.
        try? storage.bundles.prune(keeping: ClozeLocalRetention.referencedLeases(state))
    }

    func hasUnfinishedWork(targetID: String) -> Bool {
        state.prompts[targetID] != nil || pendingTargetIDs.contains(targetID)
    }

    /// Dismiss an expired or unwanted display without erasing its exposure receipts.
    func abandon(targetID: String) throws {
        try update { $0.prompts.removeValue(forKey: targetID) }
    }

    func lease(_ leaseID: String) throws -> ClozePreparedLease {
        guard let storage else { throw CancellationError() }
        if let cached = cachedLeases[leaseID] { return cached }
        let loaded = try storage.bundles.load(leaseID)
        cachedLeases[leaseID] = loaded
        return loaded
    }

    func recoverAccount(userID: Int) throws -> URL? {
        let candidate = ClozeLocalStorage(userID: userID, root: storageRoot)
        let preserved = try candidate.preserveForRecovery()
        // A failed move leaves the current account and its durable state usable.
        if activeUserID == userID {
            deactivate()
            try activate(userID: userID)
        }
        return preserved
    }

    func removeAccount(userID: Int) throws {
        if activeUserID == userID { deactivate() }
        try ClozeLocalStorage(userID: userID, root: storageRoot).remove()
    }

    func retryRejected(attemptID: String) throws {
        try update { next in
            for index in next.pending.indices where next.pending[index].event.attemptId == attemptID {
                next.pending[index].rejection = nil
            }
            for index in next.playbacks.indices where next.playbacks[index].attemptID == attemptID {
                next.playbacks[index].rejection = nil
            }
            for index in next.undos.indices where next.undos[index].attemptID == attemptID {
                next.undos[index].rejection = nil
            }
            for index in next.reports.indices where next.reports[index].attemptID == attemptID {
                next.reports[index].rejection = nil
            }
        }
    }

    func flush(reconcile: @escaping @MainActor (ClozeOfflineOutcome) async throws -> Void) async throws {
        if let flushTask { return try await flushTask.value }
        guard let userID = activeUserID else { throw CancellationError() }
        let operationGeneration = generation
        let token = api.accessToken
        let task = Task { @MainActor [weak self] in
            guard let self else { throw CancellationError() }
            try await drain(userID: userID, generation: operationGeneration, token: token, reconcile: reconcile)
        }
        flushTask = task
        defer { if generation == operationGeneration { flushTask = nil } }
        try await task.value
    }

    private func drain(userID: Int, generation operationGeneration: Int, token: String?,
                       reconcile: @escaping @MainActor (ClozeOfflineOutcome) async throws -> Void) async throws {
        while true {
            try ensureActive(userID, generation: operationGeneration)
            if let pending = state.pending.first(where: { !isRejected($0.event.attemptId) }) {
                guard let outcome = try await submit(pending, userID: userID, generation: operationGeneration, token: token) else { continue }
                try await reconcile(outcome)
                try ensureActive(userID, generation: operationGeneration)
                try acknowledge(pending, outcome: outcome)
                continue
            }
            if try await drainActivity(userID: userID, generation: operationGeneration, token: token, reconcile: reconcile) { continue }
            if let edit = nextReviewEdit {
                try await submitEdit(edit, userID: userID, generation: operationGeneration, token: token)
                continue
            }
            return
        }
    }

    private func submitEdit(_ edit: ClozeReviewEdit, userID: Int, generation: Int, token: String?) async throws {
        guard let token else { throw CancellationError() }
        do {
            try await edit.apply(api: api, token: token)
        } catch {
            try ensureActive(userID, generation: generation)
            guard edit.isConflict(error) else { throw error }
            try update { snapshot in
                guard let index = snapshot.edits.firstIndex(where: { $0.id == edit.id }) else { return }
                snapshot.edits[index].rejection = "Couldn’t apply the card edit. " + error.localizedDescription
            }
            return
        }
        try ensureActive(userID, generation: generation)
        try update { snapshot in
            snapshot.edits.removeAll { $0.id == edit.id }
            if let id = snapshot.leaseIDs[edit.targetID] { snapshot.progress[id]?.requiresRefresh = true }
        }
    }

    private func drainActivity(userID: Int, generation: Int, token: String?,
                               reconcile: @MainActor (ClozeOfflineOutcome) async throws -> Void) async throws -> Bool {
        guard let activity = ClozePendingActivity.next(in: state) else { return false }
        guard let outcome = try await submitActivity(activity, userID: userID, generation: generation, token: token) else { return true }
        try await reconcile(outcome)
        try ensureActive(userID, generation: generation)
        try update { activity.acknowledge(in: &$0, outcome: outcome) }
        return true
    }

    private func submitActivity(_ activity: ClozePendingActivity, userID: Int, generation: Int,
                                token: String?) async throws -> ClozeOfflineOutcome? {
        do {
            let outcome = try await activity.send(api: api, token: token)
            try ensureActive(userID, generation: generation)
            return outcome
        } catch {
            try ensureActive(userID, generation: generation)
            guard Self.isPermanentRejection(error) else { throw error }
            try update { activity.reject(in: &$0, message: error.localizedDescription) }
            return nil
        }
    }

    private func acknowledge(_ pending: ClozePendingUpload, outcome: ClozeOfflineOutcome) throws {
        // Keep the receipt pending until canonical tombstones and card changes are consumed.
        try update {
            if Self.needsProjectionRefresh(outcome, pending: pending) { $0.progress[pending.leaseID]?.requiresRefresh = true }
            $0.outcomes[outcome.attemptId] = outcome
            $0.outcomeRecordedAt[outcome.attemptId] = .now
            $0.pending.removeAll { $0.id == pending.id }
        }
    }


    private func submit(_ pending: ClozePendingUpload, userID: Int, generation operationGeneration: Int,
                        token: String?) async throws -> ClozeOfflineOutcome? {
        do {
            let result: ClozeOutcomeResponse = try await api.request(
                "/api/study/cloze-pilot/\(pending.targetID)/offline/\(pending.leaseID)/events",
                method: "POST", body: pending.event, authorizationToken: token)
            try ensureActive(userID, generation: operationGeneration)
            return result.outcome
        } catch {
            try ensureActive(userID, generation: operationGeneration)
            guard Self.isPermanentRejection(error) else { throw error }
            try reject(attemptID: pending.event.attemptId, message: error.localizedDescription)
            return nil
        }
    }

    private func isRejected(_ attemptID: String) -> Bool {
        state.pending.contains { $0.event.attemptId == attemptID && $0.rejection != nil }
    }

    private func reject(attemptID: String, message: String) throws {
        try update { next in
            for index in next.pending.indices where next.pending[index].event.attemptId == attemptID {
                next.pending[index].rejection = message
                next.progress[next.pending[index].leaseID]?.requiresRefresh = true
            }
        }
    }

    private func ensureActive(_ userID: Int, generation expected: Int) throws {
        guard activeUserID == userID, generation == expected, !Task.isCancelled else { throw CancellationError() }
    }

    private static func needsProjectionRefresh(_ outcome: ClozeOfflineOutcome, pending: ClozePendingUpload) -> Bool {
        !outcome.invalidatedReviewIds.isEmpty || (outcome.status == "practice" && pending.event.kind.changesSchedule)
    }

    private static func isPermanentRejection(_ error: any Error) -> Bool {
        guard case let APIClientError.rejected(status, _) = error else { return false }
        return [400, 404, 409, 422].contains(status)
    }
}
