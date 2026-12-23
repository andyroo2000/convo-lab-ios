import Foundation

/// Load each family's immutable bundle once for a queue/count calculation.
@MainActor
struct ClozeOfflineQueueSnapshot {
    struct Family {
        let lease: ClozePreparedLease
        let progress: ClozeLocalProgress
    }
    private var families: [String: Family] = [:]
    private let prompts: [String: ClozeFrozenPrompt]
    private let at: Date

    init(cards: [StudyCard], outbox: ClozeOfflineOutbox, at: Date) {
        self.at = at
        prompts = outbox.state.prompts
        for target in Set(cards.compactMap(\.clozeTargetId)) {
            if prompts[target] == nil, outbox.hasPendingEdit(targetID: target) { continue }
            guard let id = outbox.state.leaseIDs[target], let lease = try? outbox.lease(id),
                  at <= lease.expiresAt, lease.snapshot.cards.contains(where: { $0.id == lease.snapshot.productionCardId }),
                  let progress = try? outbox.state.progress[id] ?? ClozeLocalProgress(lease: lease) else { continue }
            families[target] = Family(lease: lease, progress: progress)
        }
    }

    func family(for card: StudyCard) -> Family? {
        guard let target = card.clozeTargetId else { return nil }
        return families[target]
    }

    func availableAt(_ card: StudyCard) -> Date? {
        guard let family = family(for: card) else { return nil }
        if let target = card.clozeTargetId, let prompt = prompts[target], prompt.event.cardId != card.reviewCardID { return nil }
        return ClozeOfflineAvailability.nextDate(cardID: card.reviewCardID, lease: family.lease, progress: family.progress)
    }

    func isPrepared(_ card: StudyCard) -> Bool {
        guard let family = family(for: card), family.progress.requiresRefresh != true else { return false }
        if card.state.queueState == "new" { return family.progress.introductions[card.reviewCardID] != nil }
        return true
    }

    func isReady(_ card: StudyCard) -> Bool {
        availableAt(card).map { $0 <= at } ?? false
    }

    func ordered(_ cards: [StudyCard]) -> [StudyCard] {
        var result = cards
        let indices = cards.indices.filter { cards[$0].requiresClozeAttempt }
        let rotating = orderedRotating(indices.map { cards[$0] })
        for (index, card) in zip(indices, rotating) { result[index] = card }
        return result
    }

    private func orderedRotating(_ cards: [StudyCard]) -> [StudyCard] {
        cards.sorted { left, right in
            let lhs = left.state.dueAt ?? .distantPast
            let rhs = right.state.dueAt ?? .distantPast
            if lhs != rhs { return lhs < rhs }
            let leftProduction = family(for: left)?.lease.snapshot.productionCardId == left.reviewCardID
            let rightProduction = family(for: right)?.lease.snapshot.productionCardId == right.reviewCardID
            if leftProduction != rightProduction { return leftProduction }
            return left.reviewCardID < right.reviewCardID
        }
    }
}
