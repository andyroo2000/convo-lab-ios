import Foundation

@MainActor
@Observable
final class ClozeStudyCoordinator {
    struct Operation {
        let userID: Int
        let generation: Int
        let token: String?
    }
    let outbox: ClozeOfflineOutbox
    private let api: APIClient
    private var userID: Int?
    private var generation = 0
    private(set) var recoveryMessage: String?

    init(api: APIClient, root: URL = URL.applicationSupportDirectory.appending(path: "RotatingCloze")) {
        self.api = api
        outbox = ClozeOfflineOutbox(api: api, root: root)
    }

    func activate(userID: Int) {
        guard self.userID != userID else { return }
        deactivate()
        self.userID = userID
        do { try outbox.activate(userID: userID) }
        catch { recoveryMessage = error.localizedDescription }
    }

    func deactivate() {
        generation += 1
        userID = nil
        recoveryMessage = nil
        outbox.deactivate()
    }

    func prepare(targetID: String, at date: Date = .now) async throws -> ClozePreparedLease {
        let operation = try operation()
        if let current = try cached(targetID: targetID, at: date) { return current }
        guard !outbox.hasUnfinishedWork(targetID: targetID) else { throw ClozeProjectionError.pendingReviews }
        let id = outbox.state.preparing[targetID] ?? ClientIdentifier.ulid().lowercased()
        try outbox.update { $0.preparing[targetID] = id }
        let response: ClozeLeaseResponse = try await api.request(
            "/api/study/cloze-pilot/\(targetID)/offline/\(id)", method: "POST", authorizationToken: operation.token)
        try ensureCurrent(operation)
        guard response.lease.id == id, response.lease.snapshot.target.id == targetID else { throw APIClientError.invalidResponse }
        do {
            guard response.lease.expiresAt > date else { throw ClozeProjectionError.unavailable }
            try outbox.cache(response.lease)
        } catch {
            // A newly frozen/graded local attempt can win while preparation is awaiting the network.
            // Do not later adopt this now-stale snapshot under the original preparation identity.
            try outbox.update { $0.preparing.removeValue(forKey: targetID) }
            throw error
        }
        try outbox.update { $0.preparing.removeValue(forKey: targetID) }
        return response.lease
    }

    func reserveIntroduction(lease: ClozePreparedLease, cardID: String) async throws {
        let operation = try operation()
        var progress = try outbox.state.progress[lease.id] ?? ClozeLocalProgress(lease: lease)
        if progress.introductions[cardID] != nil { return }
        let key = "\(lease.id):\(cardID)"
        let id = outbox.state.introductionRequests[key] ?? ClientIdentifier.ulid().lowercased()
        try outbox.update { $0.introductionRequests[key] = id }
        let response: ClozeIntroductionResponse = try await api.request(
            "/api/study/cloze-pilot/\(lease.snapshot.target.id)/offline/\(lease.id)/introductions/\(id)",
            method: "POST", body: ["cardId": cardID], authorizationToken: operation.token)
        try ensureCurrent(operation)
        guard response.reservation.id == id, response.reservation.cardId == cardID,
              response.reservation.leaseId == lease.id else { throw APIClientError.invalidResponse }
        // Preserve progress created by another operation while this request was in flight.
        progress = outbox.state.progress[lease.id] ?? progress
        progress.introductions[cardID] = response.reservation.reservedAt
        try outbox.update {
            $0.progress[lease.id] = progress
            $0.introductionRequests.removeValue(forKey: key)
        }
    }

    func recover() throws -> URL? {
        guard let userID else { throw CancellationError() }
        generation += 1
        let preserved = try outbox.recoverAccount(userID: userID)
        try outbox.activate(userID: userID)
        recoveryMessage = nil
        return preserved
    }

    private func cached(targetID: String, at date: Date) throws -> ClozePreparedLease? {
        if let prompt = outbox.state.prompts[targetID] { return try outbox.lease(prompt.leaseID) }
        guard let id = outbox.state.leaseIDs[targetID], let lease = try? outbox.lease(id) else { return nil }
        if outbox.hasUnfinishedWork(targetID: targetID) { return lease }
        guard lease.expiresAt > date, outbox.state.progress[id]?.requiresRefresh != true else { return nil }
        guard (try? ClozeProductionRun.from(lease.snapshot.target.evidence)) != nil else { return nil }
        return lease
    }

    private func operation() throws -> Operation {
        guard let userID, outbox.activeUserID == userID else { throw CancellationError() }
        return Operation(userID: userID, generation: generation, token: api.accessToken)
    }

    private func ensureCurrent(_ operation: Operation) throws {
        guard userID == operation.userID, generation == operation.generation, !Task.isCancelled else { throw CancellationError() }
    }
}

struct ClozeIntroductionResponse: nonisolated Decodable, Sendable {
    struct Reservation: nonisolated Decodable, Sendable {
        let id: String
        let cardId: String
        let leaseId: String
        let reservedAt: Date
        let expiresAt: Date
    }
    let reservation: Reservation
}
