import Foundation

enum ClozePromptProjection {
    struct Selection {
        let card: StudyCard
        let context: ClozePreparedSnapshot.Context?
        let rotationAfterGrade: ClozePreparedSnapshot.Rotation
        let repeating: Bool

        func validateRetry(of previous: ClozeOfflineEvent?) throws {
            guard let previous else { return }
            guard context?.id == previous.contextId, context?.revision == previous.contextRevision else {
                throw ClozeProjectionError.unavailable
            }
        }
    }

    static func select(lease: ClozePreparedLease, progress: ClozeLocalProgress, cardID: String,
                       at date: Date, practice: Bool, practiceContextID: String? = nil) throws -> Selection {
        guard lease.id == progress.leaseID, lease.issuedAt <= date, date <= lease.expiresAt,
              let card = progress.cards[cardID] else { throw ClozeProjectionError.unavailable }
        guard !["suspended", "buried"].contains(card.state.queueState) else { throw ClozeProjectionError.unavailable }
        if !practice { try requireAvailable(lease: lease, progress: progress, card: card, at: date) }
        guard cardID == lease.snapshot.productionCardId else {
            return Selection(card: card, context: nil, rotationAfterGrade: progress.rotation,
                repeating: progress.sameDayRelearning(card: card, at: date, timeZone: lease.snapshot.target.timeZone))
        }
        var snapshot = lease.snapshot
        snapshot.rotation = progress.rotation
        let repeatID = practiceContextID ?? progress.repeatingContext(card: card, at: date, timeZone: snapshot.target.timeZone)
        guard let context = ClozeRotation.next(snapshot: &snapshot, repeating: repeatID) else { throw ClozeProjectionError.unavailable }
        return Selection(card: frozenCard(card, context: context), context: context,
            rotationAfterGrade: snapshot.rotation,
            repeating: progress.sameDayRelearning(card: card, at: date, timeZone: snapshot.target.timeZone))
    }

    private static func requireAvailable(lease: ClozePreparedLease, progress: ClozeLocalProgress,
                                         card: StudyCard, at date: Date) throws {
        guard progress.requiresRefresh != true else { throw ClozeProjectionError.unavailable }
        guard let available = ClozePolicyProjection.availableAt(cardID: card.reviewCardID, lease: lease, progress: progress),
              available <= date, progress.separated(cardID: card.reviewCardID, at: date) else { throw ClozeProjectionError.unavailable }
        if let due = card.state.dueAt, due > date { throw ClozeProjectionError.unavailable }
        if card.state.queueState == "new" {
            guard let reserved = progress.introductions[card.reviewCardID], reserved <= date else { throw ClozeProjectionError.unavailable }
        }
    }

    static func frozenCard(_ card: StudyCard, context: ClozePreparedSnapshot.Context) -> StudyCard {
        StudyCard(id: card.id, syncId: card.syncId, noteId: card.noteId, revision: card.revision,
            cardType: card.cardType, prompt: context.bundle.prompt, answer: context.bundle.answer,
            state: card.state, answerAudioSource: nil, masteryLevel: card.masteryLevel,
            variantGroupId: card.variantGroupId, variantStatus: card.variantStatus,
            clozeTargetId: card.clozeTargetId, requiredReviewCapability: card.requiredReviewCapability,
            introductionCohortId: card.introductionCohortId, selectionPolicy: card.selectionPolicy,
            priorityUntil: card.priorityUntil, introductionAvailableAt: card.introductionAvailableAt,
            createdAt: card.createdAt, updatedAt: card.updatedAt)
    }
}
