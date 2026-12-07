import Foundation
import SwiftData

extension StudyStore {
    func prepareClozeReserve(_ cards: [StudyCard], userID: Int, generation: Int, preparesMedia: Bool) async throws {
        let grouped = Dictionary(grouping: cards.filter { $0.clozeTargetId != nil }, by: { $0.clozeTargetId! })
        for target in grouped.keys.sorted() {
            let lease = try await clozeStudy.prepare(targetID: target)
            guard isCurrentActivation(userID, generation: generation) else { throw CancellationError() }
            for card in grouped[target] ?? [] where card.state.queueState == "new" {
                try await clozeStudy.reserveIntroduction(lease: lease, cardID: card.reviewCardID)
            }
            if preparesMedia {
                await mediaCache.prepare(urls: clozeBundleMedia(lease), category: "offline-study")
            }
            guard isCurrentActivation(userID, generation: generation) else { throw CancellationError() }
        }
    }

    func clozeBundleMedia(_ lease: ClozePreparedLease) -> [URL] {
        let cards = lease.snapshot.cards.map(\.card)
        guard let production = cards.first(where: { $0.reviewCardID == lease.snapshot.productionCardId }) else { return [] }
        let presentations = lease.snapshot.contexts.map { ClozePromptProjection.frozenCard(production, context: $0) }
        return Array(Set((cards.filter { $0.reviewCardID != lease.snapshot.productionCardId } + presentations).flatMap(\.mediaURLs)))
    }

    func updateClozePreparedState(_ cards: [StudyCard], userID: Int) throws {
        let snapshot = ClozeOfflineQueueSnapshot(cards: cards, outbox: clozeStudy.outbox, at: .now)
        let rotating = cards.filter(\.requiresClozeAttempt)
        let families = Dictionary(rotating.compactMap { snapshot.family(for: $0) }.map { ($0.lease.id, $0) }, uniquingKeysWith: { first, _ in first })
        let readyLeases = Set(families.values.filter(clozeMediaIsCached).map { $0.lease.id })
        let ready = rotating.filter { readyLeases.contains(snapshot.family(for: $0)?.lease.id ?? "") }
            .reduce(into: Set<String>()) { $0.formUnion(StudyCardIdentity.identifiers(for: $1)) }
        let identifiers = rotating.reduce(into: Set<String>()) { $0.formUnion(StudyCardIdentity.identifiers(for: $1)) }
        let records = try context.fetch(FetchDescriptor<LocalCardRecord>(predicate: #Predicate { $0.userID == userID }))
        for record in records where !identifiers.isDisjoint(with: [record.normalizedID, record.syncID]) {
            record.mediaPreparedAt = ready.isDisjoint(with: [record.normalizedID, record.syncID]) ? nil : .now
        }
        try context.save()
    }

    private func clozeMediaIsCached(_ family: ClozeOfflineQueueSnapshot.Family) -> Bool {
        guard family.progress.requiresRefresh != true else { return false }
        let urls = clozeBundleMedia(family.lease)
        let cached = mediaCache.cachedKeys(for: urls)
        return urls.allSatisfy { cached.contains(MediaCache.stableCacheKey(for: $0)) }
    }

    func canActivateOfflineCloze(_ card: StudyCard, snapshot: ClozeOfflineQueueSnapshot, excluding families: Set<String>) -> Bool {
        guard card.requiresClozeAttempt else { return true }
        guard let target = card.clozeTargetId, !clozeSkippedTargetIDs.contains(target), !families.contains(target) else { return false }
        return snapshot.isReady(card)
    }

}
