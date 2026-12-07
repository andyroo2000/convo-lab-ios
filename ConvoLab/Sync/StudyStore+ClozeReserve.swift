import Foundation
import SwiftData

struct ClozeReservePreparationError: LocalizedError {
    let message: String
    var errorDescription: String? { "Some rotating cards could not be prepared offline: \(message)" }
}

extension StudyStore {
    func prepareClozeReserve(_ cards: [StudyCard], userID: Int, generation: Int, preparesMedia: Bool, scope: ClozeLessonScope? = nil) async throws {
        let targets = cards.compactMap { card in card.clozeTargetId.map { ($0, card) } }
        let grouped = Dictionary(grouping: targets, by: { $0.0 }).mapValues { $0.map { $0.1 } }
        clozeOfflinePreparationErrors = clozeOfflinePreparationErrors.filter { grouped[$0.key] != nil }
        for target in grouped.keys.sorted() {
            do {
                let retriesMedia = clozeOfflinePreparationErrors[target] != nil
                try await prepareClozeFamily(target, cards: grouped[target] ?? [], userID: userID, generation: generation, preparesMedia: preparesMedia || retriesMedia, scope: scope)
                clozeOfflinePreparationErrors.removeValue(forKey: target)
            } catch {
                guard isCurrentActivation(userID, generation: generation), !Task.isCancelled else { throw CancellationError() }
                if error is CancellationError { throw error }
                clozeOfflinePreparationErrors[target] = error.localizedDescription
            }
        }
    }

    private func prepareClozeFamily(_ target: String, cards: [StudyCard], userID: Int, generation: Int, preparesMedia: Bool, scope: ClozeLessonScope?) async throws {
        let lease = try await clozeStudy.prepare(targetID: target)
        guard isCurrentActivation(userID, generation: generation) else { throw CancellationError() }
        let urls = try clozeBundleMedia(lease)
        for card in cards where card.state.queueState == "new" {
            try await clozeStudy.reserveIntroduction(lease: lease, cardID: card.reviewCardID, scope: scope)
        }
        if preparesMedia {
            await mediaCache.prepare(urls: urls, category: "offline-study")
            guard isCurrentActivation(userID, generation: generation) else { throw CancellationError() }
            guard clozeMediaIsCached(urls) else {
                throw ClozeReservePreparationError(message: "Some sentence audio is still unavailable. Retry when connected.")
            }
        }
        guard isCurrentActivation(userID, generation: generation) else { throw CancellationError() }
    }

    func clozeBundleMedia(_ lease: ClozePreparedLease) throws -> [URL] {
        let cards = lease.snapshot.cards.map(\.card)
        guard let production = cards.first(where: { $0.reviewCardID == lease.snapshot.productionCardId }) else {
            throw APIClientError.invalidResponse
        }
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
        for record in try StudyClozePreparedRecords.fetch(context: context, userID: userID, identifiers: identifiers) {
            record.mediaPreparedAt = ready.isDisjoint(with: [record.normalizedID, record.syncID]) ? nil : (record.mediaPreparedAt ?? .now)
        }
        try context.save()
    }

    private func clozeMediaIsCached(_ family: ClozeOfflineQueueSnapshot.Family) -> Bool {
        guard family.progress.requiresRefresh != true, let urls = try? clozeBundleMedia(family.lease) else { return false }
        return clozeMediaIsCached(urls)
    }

    private func clozeMediaIsCached(_ urls: [URL]) -> Bool {
        let cached = mediaCache.cachedKeys(for: urls)
        return urls.allSatisfy { cached.contains(MediaCache.stableCacheKey(for: $0)) }
    }

    func canActivateOfflineCloze(_ card: StudyCard, snapshot: ClozeOfflineQueueSnapshot, excluding families: Set<String>) -> Bool {
        guard card.requiresClozeAttempt else { return true }
        guard let target = card.clozeTargetId, !clozeSkippedTargetIDs.contains(target), !families.contains(target) else { return false }
        if let prompt = clozeStudy.outbox.state.prompts[target] { return prompt.event.cardId == card.reviewCardID }
        return snapshot.isReady(card)
    }
}
