import Foundation

extension StudyStore {
    var clozeLessonScope: ClozeLessonScope {
        ClozeLessonScope(pileID: activePileID, cohortID: activeLessonCohortID)
    }

    func beginClozeReview(card: StudyCard, practice: Bool, lesson: Bool = false) async throws -> ClozeFrozenPrompt {
        try requirePersistentWrites()
        guard let target = card.clozeTargetId else { throw ClozeProjectionError.unavailable }
        if lesson, !practice, let retry = clozeLessonRetries[target], retry.cardId == card.reviewCardID {
            // The lesson already owns a valid bundle, even if passive sync has requested a refresh.
            return try clozeStudy.outbox.beginLessonRetry(targetID: target, previous: retry)
        }
        let lease = try await clozeStudy.prepare(targetID: target)
        try Task.checkCancellation()
        if card.state.queueState == "new", !practice {
            try await clozeStudy.reserveIntroduction(lease: lease, cardID: card.reviewCardID, scope: lesson ? clozeLessonScope : nil)
            try Task.checkCancellation()
        }
        if lesson && !practice { return try clozeStudy.outbox.beginLesson(targetID: target, cardID: card.reviewCardID) }
        return try clozeStudy.outbox.begin(targetID: target, cardID: card.reviewCardID, practice: practice)
    }

    func gradeClozeReview(targetID: String, rating: ReviewRating, lessonQuiz: Bool = false) throws -> ClozeLocalGradeResult {
        try requirePersistentWrites()
        guard let userID = activeUserID else { throw CancellationError() }
        let result = try clozeStudy.outbox.grade(targetID: targetID, rating: rating)
        // The file outbox is authoritative once committed; a SQLite projection failure cannot ask for another grade.
        if !result.practice {
            let staged = StagedStudyReview(eventID: result.event.attemptId, cardBefore: result.before, cardAfter: result.after)
            _ = applyOptimisticReview(staged, originalCard: result.before, rating: rating)
            dismissMasteryAnimation()
            clozeSessionGrades[result.event.attemptId] = result.before.id
            do {
                try upsertLocalCard(result.after, markedDirty: false)
                try localCardRepository.record(matching: result.after, userID: userID)?.isInActiveSession = false
                try context.save()
                localCardRepository.clearDecodedCache()
            } catch { storageWriteErrorMessage = error.localizedDescription }
        }
        cards.removeAll { $0.clozeTargetId == targetID }
        if lessonQuiz {
            clozeLessonRetries[targetID] = rating == .again ? result.event : nil
            if rating == .again { cards.append(result.before) }
        }
        return result
    }

    func clearClozeLessonRetries() {
        let outbox = clozeStudy.outbox
        for target in clozeLessonRetries.keys where outbox.state.prompts[target]?.isLessonRetry == true {
            do { try outbox.abandon(targetID: target) }
            catch { storageWriteErrorMessage = error.localizedDescription }
        }
        clozeLessonRetries.removeAll()
    }

    func flushClozeReviews() async throws {
        guard !clozeStudy.outbox.syncTargetIDs.isEmpty else { return }
        guard let userID = activeUserID else { throw CancellationError() }
        let generation = accountActivationGeneration
        let targets = clozeStudy.outbox.syncTargetIDs
        let edits = clozeStudy.outbox.state.edits
        try await clozeStudy.outbox.flush { outcome in
            try await self.reconcileClozeOutcome(outcome, userID: userID, generation: generation)
        }
        guard isCurrentActivation(userID, generation: generation) else { throw CancellationError() }
        if edits.contains(where: { !clozeStudy.outbox.state.edits.contains($0) }) {
            try await pullCardChangesForProgressionRevalidation(userID: userID, activationGeneration: generation)
            guard isCurrentActivation(userID, generation: generation) else { throw CancellationError() }
        }
        try clozeStudy.outbox.update { snapshot in
            for target in targets where !clozeStudy.outbox.hasUnfinishedWork(targetID: target) {
                if let lease = snapshot.leaseIDs[target] { snapshot.progress[lease]?.requiresRefresh = true }
            }
        }
        if !lessonSessionIsPresented { loadLocalCards(userID: userID) }
        loadLibraryCards(userID: userID)
        await refreshOverview()
    }

    private func reconcileClozeOutcome(_ outcome: ClozeOfflineOutcome, userID: Int, generation: Int) async throws {
        try invalidateClozeProjection(outcome)
        if Self.clozeOutcomeChangesSchedule(outcome) {
            try await pullCardChangesForProgressionRevalidation(userID: userID, activationGeneration: generation)
        }
        // Playback uses this callback only for canonical sync, never to increment grading counters.
        if outcome.status == "practice" { removeClozeCompletion(attemptID: outcome.attemptId) }
        for id in outcome.invalidatedReviewIds { removeClozeCompletion(attemptID: id) }
    }

    static func clozeOutcomeChangesSchedule(_ outcome: ClozeOfflineOutcome) -> Bool {
        ["graded", "practice"].contains(outcome.status) || !outcome.invalidatedReviewIds.isEmpty
    }

    private func invalidateClozeProjection(_ outcome: ClozeOfflineOutcome) throws {
        var affected = Set(outcome.invalidatedReviewIds)
        if outcome.status == "practice" { affected.insert(outcome.attemptId) }
        guard !affected.isEmpty else { return }
        try clozeStudy.outbox.update { snapshot in
            for pending in snapshot.pending where affected.contains(pending.event.attemptId) {
                snapshot.progress[pending.leaseID]?.requiresRefresh = true
            }
            // A late playback can invalidate an already acknowledged review from this lease.
            for playback in snapshot.playbacks where playback.attemptID == outcome.attemptId {
                snapshot.progress[playback.leaseID]?.requiresRefresh = true
            }
        }
    }

    private func removeClozeCompletion(attemptID: String) {
        invalidatedClozeReviewIDs.insert(attemptID)
        guard let cardID = clozeSessionGrades.removeValue(forKey: attemptID) else { return }
        if !clozeSessionGrades.values.contains(cardID) { sessionCompletedCardIDs.remove(cardID) }
        if let wasFailed = sessionFailureWasPresentByEventID.removeValue(forKey: attemptID) {
            if wasFailed { sessionFailedCardIDs.insert(cardID) } else { sessionFailedCardIDs.remove(cardID) }
        }
    }

    func closeClozePrompt(targetID: String) throws {
        try clozeStudy.outbox.abandon(targetID: targetID)
        clozeLessonRetries.removeValue(forKey: targetID)
        clozeSkippedTargetIDs.insert(targetID)
        cards.removeAll { $0.clozeTargetId == targetID }
    }

    func reportClozeContext(targetID: String) throws {
        try requirePersistentWrites()
        try clozeStudy.outbox.report(targetID: targetID)
        clozeLessonRetries.removeValue(forKey: targetID)
        clozeSkippedTargetIDs.insert(targetID)
        cards.removeAll { $0.clozeTargetId == targetID }
    }

    func clozeProjectedCard(_ card: StudyCard) -> StudyCard {
        guard let target = card.clozeTargetId, clozeStudy.outbox.hasUnfinishedWork(targetID: target),
              let leaseID = clozeStudy.outbox.state.leaseIDs[target],
              let progress = clozeStudy.outbox.state.progress[leaseID], progress.requiresRefresh != true,
              let projected = progress.cards[card.reviewCardID] else { return card }
        return card.preservingSchedule(from: projected)
    }

    func clozeSessionCards(_ candidates: [StudyCard], allowsPreparation: Bool = false) -> [StudyCard] {
        var families = Set<String>()
        let snapshot = ClozeOfflineQueueSnapshot(cards: candidates, outbox: clozeStudy.outbox, at: .now)
        return candidates.compactMap { candidate in
            let card = clozeProjectedCard(candidate)
            guard card.requiresClozeAttempt else { return card }
            guard let target = card.clozeTargetId, !clozeSkippedTargetIDs.contains(target),
                  clozeCardCanEnterSession(card, snapshot: snapshot, allowsPreparation: allowsPreparation),
                  families.insert(target).inserted else { return nil }
            return card
        }
    }

    private func clozeCardCanEnterSession(_ card: StudyCard, snapshot: ClozeOfflineQueueSnapshot, allowsPreparation: Bool) -> Bool {
        guard let target = card.clozeTargetId else { return false }
        if let prompt = clozeStudy.outbox.state.prompts[target] { return prompt.event.cardId == card.reviewCardID }
        if clozeStudy.outbox.hasPendingEdit(targetID: target) { return clozeLessonRetries[target]?.cardId == card.reviewCardID }
        // Server-selected cards may prepare a new bundle. Restored local queues must already be ready.
        if allowsPreparation && !clozeStudy.outbox.hasUnfinishedWork(targetID: target) { return true }
        return snapshot.isReady(card)
    }
}
