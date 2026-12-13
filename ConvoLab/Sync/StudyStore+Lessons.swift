import Foundation

extension StudyStore {
    @discardableResult
    func refreshLessons() async throws -> Bool {
        let loadKind: StudySessionLoadKind = if let activeLessonCohortID {
            .introductionCohort(activeLessonCohortID)
        } else if let activePileID {
            .pile(activePileID)
        } else {
            .lessons
        }
        guard let load = try await loadCurrentStudySession(loadKind) else { return false }
        let userID = load.userID
        let session = load.response.session
        // Both ordinary and introduction-cohort lesson endpoints are bounded by
        // the API's advertised lesson_batch_size setting.
        guard session.cards.count <= capabilities.settings.lessonBatchSize.max else {
            throw OversizedLessonSessionError()
        }
        let pendingReviewState = try reviewOutbox.pendingState()
        let lessonCards = try eligibleSessionCards(
            from: session.cards,
            pendingReviewState: pendingReviewState
        )
        let resolvedSettings = StudySettingsPolicy.settings(
            from: session.overview,
            fallbackReviewTimeBudget: resolvedReviewTimeBudget(),
            existingLaneWeights: studySettings?.newCardLaneWeights,
            capabilities: capabilities
        )
        setOverview(StudySettingsPolicy.applying(
            resolvedSettings,
            to: reconcileReviewOverview(session.overview, pending: pendingReviewState),
            preservingJLPTMasteryFrom: overview
        ))
        studySettings = resolvedSettings
        studySurfaceRevision += 1
        clearClozeLessonRetries()
        cards = lessonCards
        sessionKind = "lessons"
        sessionInitialCardCount = lessonCards.count
        sessionCompletedCardIDs = []
        masteryAnimation = nil
        if lessonSessionIsPresented {
            // Keep the review queue durable while its presentation is suspended.
            // Lesson cards are cached locally without taking over active-review flags.
            try localCardRepository.mergeOfflineReserve(
                lessonCards,
                userID: userID,
                preservingActiveSessionOrder: true
            )
        } else {
            try localCardRepository.replaceActiveSession(with: lessonCards, userID: userID)
        }
        loadLibraryCards(userID: userID)
        let mediaURLs = lessonCards.filter { !$0.requiresClozeAttempt }.flatMap(\.mediaURLs)
        await mediaCache.prepare(urls: mediaURLs, category: "active-lesson")
        guard sessionLoadingService.isCurrent(load) else { return false }
        try await prepareClozeReserve(lessonCards, userID: userID, generation: accountActivationGeneration,
                                      preparesMedia: true, scope: clozeLessonScope)
        if sessionLoadingService.isCurrent(load) {
            markPrepared(cards: lessonCards)
        }
        return true
    }
}
