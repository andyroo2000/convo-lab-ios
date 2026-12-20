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
        var mediaByTarget: [String: [URL]] = [:]
        for target in grouped.keys.sorted() {
            do {
                let lease = try await clozeStudy.prepare(targetID: target)
                try checkClozePreparation(userID, generation: generation)
                let urls = try clozeBundleMedia(lease)
                if preparesMedia || clozeOfflinePreparationErrors[target] != nil {
                    mediaByTarget[target] = urls
                }
                for card in grouped[target] ?? [] where card.state.queueState == "new" {
                    try await clozeStudy.reserveIntroduction(lease: lease, cardID: card.reviewCardID, scope: scope)
                    try checkClozePreparation(userID, generation: generation)
                }
                clozeOfflinePreparationErrors.removeValue(forKey: target)
            } catch {
                try checkClozePreparation(userID, generation: generation)
                if error is CancellationError { throw error }
                clozeOfflinePreparationErrors[target] = error.localizedDescription
            }
        }
        try await downloadClozeMedia(mediaByTarget, userID: userID, generation: generation)
    }

    private func checkClozePreparation(_ userID: Int, generation: Int) throws {
        try Task.checkCancellation()
        guard isCurrentActivation(userID, generation: generation) else { throw CancellationError() }
    }

    private func downloadClozeMedia(_ bundles: [String: [URL]], userID: Int, generation: Int) async throws {
        guard !bundles.isEmpty else { return }
        await mediaCache.prepare(urls: bundles.values.flatMap { $0 }, category: "offline-study")
        try checkClozePreparation(userID, generation: generation)
        let missing = Set(bundles.keys).subtracting(cachedBundles(bundles))
        for target in missing where clozeOfflinePreparationErrors[target] == nil {
            clozeOfflinePreparationErrors[target] = "Some sentence audio is still unavailable. Retry when connected."
        }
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
        let ready = preparedRotatingCards(rotating, snapshot: snapshot)
            .reduce(into: Set<String>()) { $0.formUnion(StudyCardIdentity.identifiers(for: $1)) }
        let identifiers = rotating.reduce(into: Set<String>()) { $0.formUnion(StudyCardIdentity.identifiers(for: $1)) }
        for record in try StudyClozePreparedRecords.fetch(context: context, userID: userID, identifiers: identifiers) {
            record.mediaPreparedAt = ready.isDisjoint(with: [record.normalizedID, record.syncID]) ? nil : (record.mediaPreparedAt ?? .now)
        }
        try context.save()
    }

    // A new bundle can replace the recordings without changing the base card.
    // Check all current bundles in one cache lookup, including after a media clear.
    func preparedRotatingCards(_ cards: [StudyCard], snapshot: ClozeOfflineQueueSnapshot) -> [StudyCard] {
        let families = Dictionary(cards.compactMap { snapshot.family(for: $0) }.map { ($0.lease.id, $0) },
                                  uniquingKeysWith: { first, _ in first })
        let urls = families.compactMapValues { try? clozeBundleMedia($0.lease) }
        let ready = cachedBundles(urls)
        return cards.filter { card in
            guard snapshot.isPrepared(card), let family = snapshot.family(for: card) else { return false }
            return ready.contains(family.lease.id)
        }
    }

    private func cachedBundles(_ urls: [String: [URL]]) -> Set<String> {
        let keys = urls.mapValues { Set($0.map(MediaCache.stableCacheKey(for:))) }
        let cached = mediaCache.cachedKeys(forCacheKeys: Set(keys.values.joined()))
        return Set(keys.filter { $0.value.isSubset(of: cached) }.keys)
    }

    func canActivateOfflineCloze(_ card: StudyCard, snapshot: ClozeOfflineQueueSnapshot, excluding families: Set<String>) -> Bool {
        guard card.requiresClozeAttempt else { return true }
        guard let target = card.clozeTargetId, !clozeSkippedTargetIDs.contains(target), !families.contains(target) else { return false }
        if let prompt = clozeStudy.outbox.state.prompts[target] { return prompt.event.cardId == card.reviewCardID }
        return snapshot.isReady(card)
    }
}
