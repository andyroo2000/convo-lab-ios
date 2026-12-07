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
        let response: ClozeLeaseResponse = try await request(operation: operation, onRejection: {
            try self.clearPreparation(targetID: targetID, id: id)
        }) {
            try await self.api.request("/api/study/cloze-pilot/\(targetID)/offline/\(id)",
                                       method: "POST", authorizationToken: operation.token)
        }
        return try adopt(response.lease, targetID: targetID, id: id, at: date)
    }

    private func adopt(_ lease: ClozePreparedLease, targetID: String, id: String, at date: Date) throws -> ClozePreparedLease {
        guard lease.id == id, lease.snapshot.target.id == targetID else { throw APIClientError.invalidResponse }
        // An overlapping preparation may already have adopted this bundle and started a prompt.
        if let current = try cached(targetID: targetID, at: date) {
            try clearPreparation(targetID: targetID, id: id)
            return current
        }
        guard outbox.state.preparing[targetID] == id else { throw CancellationError() }
        do {
            guard lease.expiresAt > max(date, .now) else { throw ClozeProjectionError.unavailable }
            try outbox.cache(lease)
        } catch {
            // Never adopt a stale response later if local work won while the request was in flight.
            try clearPreparation(targetID: targetID, id: id)
            throw error
        }
        try clearPreparation(targetID: targetID, id: id)
        return lease
    }

    func reserveIntroduction(lease: ClozePreparedLease, cardID: String, scope: ClozeLessonScope? = nil) async throws {
        let operation = try operation()
        try requireCurrent(lease)
        let progress = try outbox.state.progress[lease.id] ?? ClozeLocalProgress(lease: lease)
        if progress.introductions[cardID] != nil { return }
        let key = "\(lease.id):\(cardID)"
        let id = outbox.state.introductionRequests[key] ?? ClientIdentifier.ulid().lowercased()
        try outbox.update {
            $0.introductionRequests[key] = id
            if $0.progress[lease.id] == nil { $0.progress[lease.id] = progress }
        }
        let response: ClozeIntroductionResponse = try await request(operation: operation, onRejection: {
            try self.outbox.update {
                if $0.introductionRequests[key] == id { $0.introductionRequests.removeValue(forKey: key) }
                $0.progress[lease.id]?.requiresRefresh = true
            }
        }) {
            try await self.api.request(
                "/api/study/cloze-pilot/\(lease.snapshot.target.id)/offline/\(lease.id)/introductions/\(id)",
                method: "POST", body: ClozeIntroductionInput(cardId: cardID, scope: scope), authorizationToken: operation.token)
        }
        try requireCurrent(lease)
        let reservation = response.reservation
        guard reservation.id == id, reservation.cardId == cardID, reservation.leaseId == lease.id,
              reservation.expiresAt == lease.expiresAt, reservation.reservedAt >= lease.issuedAt,
              reservation.reservedAt < reservation.expiresAt else { throw APIClientError.invalidResponse }
        try outbox.update {
            // Preserve progress created by another operation while this request was in flight.
            var current = $0.progress[lease.id] ?? progress
            current.introductions[cardID] = reservation.reservedAt
            $0.progress[lease.id] = current
            $0.introductionRequests.removeValue(forKey: key)
        }
    }

    private func requireCurrent(_ lease: ClozePreparedLease) throws {
        guard outbox.state.leaseIDs[lease.snapshot.target.id] == lease.id, lease.expiresAt > .now else {
            throw ClozeProjectionError.unavailable
        }
    }

    private func clearPreparation(targetID: String, id: String) throws {
        try outbox.update {
            if $0.preparing[targetID] == id { $0.preparing.removeValue(forKey: targetID) }
        }
    }

    private func request<Response>(operation: Operation, onRejection: () throws -> Void,
                                   send: () async throws -> Response) async throws -> Response {
        do {
            let response = try await send()
            try ensureCurrent(operation)
            return response
        } catch {
            try ensureCurrent(operation)
            if case let APIClientError.rejected(status, _) = error, [400, 404, 409, 410, 422].contains(status) {
                try onRejection()
            }
            // Preserve identity for lost/malformed responses: the server may have committed.
            // Authentication and rate limits also retry the same intent with a fresh operation token.
            throw error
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
        if recoveryMessage != nil { throw ClozePreparationError.recoveryRequired }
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

enum ClozePreparationError: LocalizedError {
    case recoveryRequired

    var errorDescription: String? { "Stored cloze reviews need recovery before studying can continue." }
}
