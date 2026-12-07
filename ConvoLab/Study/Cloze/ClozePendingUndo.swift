import Foundation

struct ClozePendingUndo: nonisolated Codable, Identifiable, Sendable {
    var id: String { attemptID }
    let targetID: String
    let leaseID: String
    let attemptID: String
    let cardID: String
    let timeZone: String
    var rejection: String?

    func send(api: APIClient, token: String?) async throws -> ClozeOfflineOutcome {
        do {
            let response: ClozeUndoAcknowledgement = try await api.request("/api/study/reviews/undo", method: "POST",
                body: UndoStudyReviewRequest(reviewLogId: attemptID, timeZone: timeZone), authorizationToken: token)
            guard response.reviewLogId == attemptID, response.card.reviewCardID == cardID else { throw APIClientError.invalidResponse }
        } catch APIClientError.rejected(404, let message) where message == "Study review not found." {
            // Undo hard-deletes the canonical event. A lost response or a practice-only
            // reconciliation therefore legitimately retries as not found.
        }
        return .init(attemptId: attemptID, status: "undone", reason: nil, invalidatedReviewIds: [attemptID])
    }

    static func validate(_ pending: [Self], replacing previous: [Self]) throws {
        var seen = Set<String>()
        let existing = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for undo in pending {
            guard seen.insert(undo.id).inserted else { throw ClozePendingIdentity.Conflict.duplicateReceipt }
            if let prior = existing[undo.id], !prior.matches(undo) { throw ClozePendingIdentity.Conflict.changedReceipt }
        }
    }

    private func matches(_ other: Self) -> Bool {
        targetID == other.targetID && leaseID == other.leaseID && cardID == other.cardID && timeZone == other.timeZone
    }
}

extension ClozeOfflineOutbox {
    func queueUndo(attemptID: String, card: StudyCard) throws {
        guard let targetID = card.clozeTargetId, let leaseID = state.leaseIDs[targetID] else { throw ClozeProjectionError.unavailable }
        if let index = state.undos.firstIndex(where: { $0.attemptID == attemptID }) {
            try update { $0.undos[index].rejection = nil }
            return
        }
        let known = state.pending.contains { $0.event.attemptId == attemptID && $0.event.cardId == card.reviewCardID && $0.event.reviewedAt != nil }
            || state.outcomes[attemptID] != nil
        guard known, state.prompts[targetID] == nil else { throw ClozeProjectionError.invalidEvent }
        let prepared = try lease(leaseID)
        var progress = try state.progress[leaseID] ?? ClozeLocalProgress(lease: prepared)
        progress.requiresRefresh = true
        try update {
            $0.undos.append(.init(targetID: targetID, leaseID: leaseID, attemptID: attemptID,
                cardID: card.reviewCardID, timeZone: prepared.snapshot.target.timeZone))
            $0.progress[leaseID] = progress
        }
    }
}

private struct ClozeUndoAcknowledgement: nonisolated Decodable {
    let reviewLogId: String
    let card: StudyCard
}
