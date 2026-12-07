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
        state.prompts[targetID] != nil || state.pending.contains { $0.targetID == targetID }
            || state.playbacks.contains { $0.targetID == targetID }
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
            // Parent phases must be accepted before playback. A rejected parent keeps its audio for recovery.
            guard let playback = state.playbacks.first(where: { candidate in
                candidate.rejection == nil && !state.pending.contains { $0.event.attemptId == candidate.attemptID }
            }) else { return }
            guard let outcome = try await submitPlayback(playback, userID: userID, generation: operationGeneration, token: token) else { continue }
            try await reconcile(outcome)
            try ensureActive(userID, generation: operationGeneration)
            try update {
                if !outcome.invalidatedReviewIds.isEmpty { $0.progress[playback.leaseID]?.requiresRefresh = true }
                $0.playbacks.removeAll { $0.id == playback.id }
            }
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

    private func submitPlayback(_ pending: ClozePendingPlayback, userID: Int, generation operationGeneration: Int,
                                token: String?) async throws -> ClozeOfflineOutcome? {
        do {
            let result: ClozePlaybackResponse = try await api.request(
                "/api/study/cloze-pilot/\(pending.targetID)/attempts/\(pending.attemptID)/audio/\(pending.id)",
                method: "POST", body: pending.event, authorizationToken: token)
            try ensureActive(userID, generation: operationGeneration)
            guard result.outcome.activityId == pending.id, result.outcome.attemptId == pending.attemptID,
                  result.outcome.status == "recorded" else { throw APIClientError.invalidResponse }
            return result.outcome.canonicalOutcome
        } catch {
            try ensureActive(userID, generation: operationGeneration)
            guard Self.isPermanentRejection(error) else { throw error }
            try update {
                guard let index = $0.playbacks.firstIndex(where: { $0.id == pending.id }) else { return }
                $0.playbacks[index].rejection = error.localizedDescription
                $0.progress[pending.leaseID]?.requiresRefresh = true
            }
            return nil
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
