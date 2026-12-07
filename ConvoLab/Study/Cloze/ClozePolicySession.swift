import Foundation

@MainActor
@Observable
final class ClozePolicySession {
    let store: StudyStore
    let targetID: String
    let ownerID: Int
    let activation: Int
    let token: String
    var target: ClozeTarget?
    var policy = ClozeLearningPolicy()
    var cards: [StudyCard] = []
    var busy = false
    var error: String?
    var savedPolicy: ClozeLearningPolicy?
    var saved: Bool { savedPolicy == policy }

    init(store: StudyStore, targetID: String) throws {
        try store.requirePersistentWrites()
        guard let ownerID = store.activeUserID, let token = store.api.accessToken else { throw CancellationError() }
        self.store = store
        self.targetID = targetID
        self.ownerID = ownerID
        self.token = token
        activation = store.accountActivationGeneration
    }

    func ensureActive() throws {
        guard store.isCurrentActivation(ownerID, generation: activation), !Task.isCancelled else { throw CancellationError() }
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
            let result: ClozeTargetsResponse = try await store.api.request("/api/study/cloze-pilot", authorizationToken: token)
            guard let loaded = result.targets.first(where: { $0.id == targetID }) else { throw APIClientError.invalidResponse }
            let settings = try ClozeLearningPolicy.decode(loaded.policy)
            _ = try await store.clozeStudy.prepare(targetID: targetID)
            try ensureActive()
            try store.clozeStudy.outbox.recordAuthoringExposure(targetID: targetID)
            target = loaded
            policy = settings
            cards = []
            savedPolicy = nil
        }
    }

    func showCards() async {
        await perform {
            guard let target else { return }
            let ids = target.cards.filter { $0.kind != "production" }.map(\.id)
            var fetched: [StudyCard] = []
            for start in stride(from: 0, to: ids.count, by: 50) {
                let batch = Array(ids[start..<min(start + 50, ids.count)])
                let response: StudyCardBatchResponse = try await store.api.request("/api/study/cards/batch", method: "POST",
                    body: StudyCardBatchRequest(ids: batch), authorizationToken: token)
                try ensureActive()
                fetched.append(contentsOf: response.cards)
            }
            guard Set(fetched.map(\.reviewCardID)) == Set(ids) else { throw APIClientError.invalidResponse }
            _ = try await store.clozeStudy.prepare(targetID: targetID)
            try ensureActive()
            try store.clozeStudy.outbox.recordAuthoringExposure(targetID: targetID)
            cards = fetched
        }
    }

    func save() async {
        await perform {
            guard let target else { return }
            guard let leaseID = store.clozeStudy.outbox.state.leaseIDs[targetID],
                  store.clozeStudy.outbox.state.progress[leaseID] != nil else { throw ClozeProjectionError.unavailable }
            let input = ClozePolicyChange(expectedVersion: target.policyVersion, settings: policy)
            // A lost response can still mean the server changed this word's scheduling policy.
            try store.clozeStudy.outbox.update { snapshot in
                snapshot.progress[leaseID]?.requiresRefresh = true
            }
            let result: ClozePolicyResponse = try await store.api.request("/api/study/cloze-pilot/\(targetID)/policy",
                method: "PUT", body: input, authorizationToken: token)
            try ensureActive()
            guard result.target.id == targetID else { throw APIClientError.invalidResponse }
            let canonical = try ClozeLearningPolicy.decode(result.target.policy)
            self.target = result.target
            policy = canonical
            savedPolicy = canonical
        }
    }
}
