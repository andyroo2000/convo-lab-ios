import Foundation
import SwiftData

extension StudyStore {
    private var nextOfflineDueAt: Date? {
        let now = dueActivationScheduler.now
        let active = Set(cards.map(\.reviewCardID))
        let snapshot = ClozeOfflineQueueSnapshot(cards: libraryCards, outbox: clozeStudy.outbox, at: now)
        let cloze = libraryCards.filter { $0.requiresClozeAttempt && !active.contains($0.reviewCardID) }
            .compactMap { snapshot.availableAt($0) }.filter { $0 > now }.min()
        let ordinary = StudySessionPolicy.nextOfflineDueAt(activeCards: cards,
            libraryCards: libraryCards.filter { !$0.requiresClozeAttempt }, at: now)
        return [cloze, ordinary].compactMap { $0 }.min()
    }

    func refreshOfflineReserve(
        userID: Int,
        activationGeneration: Int,
        clearingOtherRecords: Bool,
        preparesMedia: Bool = true
    ) async throws {
        let reserve: StudyOfflineReserve = try await api.request(
            "/api/study/offline-reserve",
            method: "POST"
        )
        guard isCurrentActivation(userID, generation: activationGeneration) else { return }
        let preservingActiveReviewQueue = lessonSessionIsPresented
        try localCardRepository.mergeOfflineReserve(
            reserve.cards,
            userID: userID,
            preservingActiveSessionOrder: preservingActiveReviewQueue
        )
        try await reconcileOmittedOfflineCards(
            reserve,
            userID: userID,
            activationGeneration: activationGeneration
        )
        guard isCurrentActivation(userID, generation: activationGeneration) else { return }
        // Reconciliation can replace or remove reviews suspended by the lesson.
        let persistedActiveCards = preservingActiveReviewQueue
            ? try localCardRepository.activeCards(userID: userID)
            : []
        offlineReserveMetadata = reserve.metadata
        cardCatalogSnapshotCache?.saveOfflineReserveMetadata(reserve.metadata, userID: userID)
        loadLibraryCards(userID: userID)
        scheduleNextOfflineActivation()
        if preparesMedia {
            let ordinary = (reserve.cards + persistedActiveCards).filter { !$0.requiresClozeAttempt }
            await mediaCache.prepare(
                urls: ordinary.flatMap(\.mediaURLs),
                category: "offline-study"
            )
        }
        guard isCurrentActivation(userID, generation: activationGeneration) else { return }
        let offlineCards = cards + reserve.cards + persistedActiveCards
        markPrepared(cards: offlineCards, clearingOtherRecords: clearingOtherRecords)
        try await prepareClozeReserve(offlineCards, userID: userID, generation: activationGeneration, preparesMedia: preparesMedia)
        guard isCurrentActivation(userID, generation: activationGeneration) else { return }
        loadLibraryCards(userID: userID)
        scheduleNextOfflineActivation()
        markPrepared(cards: offlineCards)
        if let failure = clozeOfflinePreparationErrors.values.sorted().first {
            throw ClozeReservePreparationError(message: failure)
        }
    }

    private func reconcileOmittedOfflineCards(
        _ reserve: StudyOfflineReserve,
        userID: Int,
        activationGeneration: Int
    ) async throws {
        // The feed may already be caught up while an older cached due date or
        // eligibility projection survives outside both server-selected queues.
        try await StudyOfflineCardReconciler(
            api: api, context: context, repository: localCardRepository
        ).reconcile(
            confirmedCards: cards + reserve.cards,
            at: reserve.generatedAt,
            userID: userID,
            now: { self.dueActivationScheduler.now },
            isCurrent: { self.isCurrentActivation(userID, generation: activationGeneration) },
            didReconcile: { changes in
                let update = StudyOfflineCardChanges(changes)
                self.cards = update.applying(to: self.cards, studying: true)
                self.libraryCards = update.applying(to: self.libraryCards)
                self.allCards = update.applying(to: self.allCards)
            }
        )
    }

    func activateOfflineDueCards(
        at date: Date? = nil,
        preservingCurrentOrder: Bool = true
    ) {
        guard let userID = activeUserID, !lessonSessionIsPresented else { return }
        let newlyDueCards = newlyDueOfflineCards(
            at: date ?? dueActivationScheduler.now,
            pendingDeleteIDs: (try? cardOutbox.pendingDeleteIdentifiers()) ?? [],
            inactiveRecordsByIdentifier: inactiveOfflineRecords(userID: userID)
        )
        if !newlyDueCards.isEmpty {
            publishOfflineDueCards(
                newlyDueCards,
                preservingCurrentOrder: preservingCurrentOrder
            )
        }
        scheduleNextOfflineActivation()
    }

    private func inactiveOfflineRecords(
        userID: Int
    ) -> [String: LocalCardRecord] {
        let records = (try? context.fetch(
            FetchDescriptor<LocalCardRecord>(
                predicate: #Predicate {
                    $0.userID == userID && !$0.isInActiveSession
                },
                sortBy: [SortDescriptor(\.normalizedID), SortDescriptor(\.id)]
            )
        )) ?? []
        var recordsByIdentifier: [String: LocalCardRecord] = [:]
        for record in records {
            for identifier in [record.normalizedID, record.syncID]
            where !identifier.isEmpty && recordsByIdentifier[identifier] == nil {
                recordsByIdentifier[identifier] = record
            }
        }
        return recordsByIdentifier
    }

    private func newlyDueOfflineCards(
        at activationDate: Date,
        pendingDeleteIDs: Set<String>,
        inactiveRecordsByIdentifier: [String: LocalCardRecord]
    ) -> [StudyCard] {
        var activeCardIdentifiers = cards.reduce(into: Set<String>()) {
            $0.formUnion(StudyCardIdentity.identifiers(for: $1))
        }
        var newlyDueCards: [StudyCard] = []
        var families = Set(cards.compactMap(\.clozeTargetId))
        let snapshot = ClozeOfflineQueueSnapshot(cards: libraryCards, outbox: clozeStudy.outbox, at: activationDate)
        for card in snapshot.ordered(libraryCards.map(clozeProjectedCard)) {
            guard
                !StudyCardIdentity.matches(card, any: pendingDeleteIDs),
                card.isEligibleForOfflineStudy(at: activationDate)
            else {
                continue
            }
            guard canActivateOfflineCloze(card, snapshot: snapshot, excluding: families) else { continue }
            let identifiers = StudyCardIdentity.identifiers(for: card)
            guard
                activeCardIdentifiers.isDisjoint(with: identifiers),
                let record = identifiers.lazy.compactMap({
                    inactiveRecordsByIdentifier[$0]
                }).first
            else {
                continue
            }
            activeCardIdentifiers.formUnion(identifiers)
            newlyDueCards.append(card)
            families.formUnion([card.clozeTargetId].compactMap { $0 })
            record.isInActiveSession = true
        }
        return newlyDueCards
    }

    private func publishOfflineDueCards(
        _ newlyDueCards: [StudyCard],
        preservingCurrentOrder: Bool
    ) {
        let orderedNewCards = StudySessionPolicy.offlineOrderedCards(newlyDueCards)
        cards = preservingCurrentOrder
            ? cards + orderedNewCards
            : StudySessionPolicy.offlineOrderedCards(cards + orderedNewCards)
        do {
            try context.save()
        } catch {
            handleSyncError(error)
        }
    }

    func scheduleNextOfflineActivation() {
        dueActivationScheduler.cancel()
        guard !lessonSessionIsPresented, let dueAt = nextOfflineDueAt else {
            return
        }
        dueActivationScheduler.schedule(at: dueAt) { [weak self, dueActivationScheduler] in
            self?.activateOfflineDueCards(at: dueActivationScheduler.now)
        }
    }
}
