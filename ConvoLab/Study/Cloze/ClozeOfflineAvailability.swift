import Foundation

/// Eligibility is derived from the immutable policy bundle and local exposures, never by moving dueAt.
enum ClozeOfflineAvailability {
    static func nextDate(cardID: String, lease: ClozePreparedLease, progress: ClozeLocalProgress) -> Date? {
        guard progress.requiresRefresh != true, let card = progress.cards[cardID], card.isProgressionAvailable,
              ["new", "learning", "review", "relearning"].contains(card.state.queueState),
              let policyDate = ClozePolicyProjection.availableAt(cardID: cardID, lease: lease, progress: progress) else { return nil }
        if card.state.queueState == "new", progress.introductions[cardID] == nil { return nil }
        var available = max(lease.issuedAt, policyDate, card.state.dueAt ?? .distantPast)
        for exposure in progress.exposures.values {
            let separation = exposure.cardId == cardID ? exposure.previewSeparationUntil : exposure.separationUntil
            available = max(available, separation ?? .distantPast)
        }
        guard available <= lease.expiresAt else { return nil }
        return available
    }
}
