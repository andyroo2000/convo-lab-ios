import Foundation

struct ClozeGradeProjection {
    let card: StudyCard
    let productionRun: ClozeProductionRun
    let capped: Bool

    static func apply(card: StudyCard, event: ClozeOfflineEvent, run: ClozeProductionRun,
                      production: Bool, usableContexts: Int, sameDayRelearning: Bool) throws -> Self {
        guard let reviewedAt = event.reviewedAt, event.revealedAt != nil,
              let value = event.rating, let rating = ReviewRating(rawValue: value) else { throw ClozeProjectionError.invalidEvent }
        guard event.kind.changesSchedule else { return Self(card: card, productionRun: run, capped: false) }
        if event.kind == .lesson, card.state.queueState != "new" { throw ClozeProjectionError.invalidEvent }
        var updatedRun = run
        if production { updatedRun.accept(event, sameDayRelearning: sameDayRelearning) }
        let scheduled = try card.applyingReview(rating, at: reviewedAt)
        let limit = reviewedAt.addingTimeInterval(7 * 86400)
        let needsCap = production && usableContexts >= 2 && !updatedRun.diverse
        guard needsCap, let due = scheduled.state.dueAt, due > limit else {
            return Self(card: scheduled, productionRun: updatedRun, capped: false)
        }
        return Self(card: cappedCard(scheduled, dueAt: limit), productionRun: updatedRun, capped: true)
    }

    private static func cappedCard(_ card: StudyCard, dueAt: Date) -> StudyCard {
        let scheduler = card.state.scheduler?.replacingObjectValues([
            "due": .string(ISO8601Milliseconds.string(from: dueAt)), "scheduled_days": .number(7)
        ])
        return StudyCard(id: card.id, syncId: card.syncId, noteId: card.noteId, revision: card.revision,
            cardType: card.cardType, prompt: card.prompt, answer: card.answer, serverPresentation: card.serverPresentation,
            state: .init(dueAt: dueAt, introducedAt: card.state.introducedAt, failedAt: card.state.failedAt,
                         queueState: card.state.queueState, scheduler: scheduler, source: card.state.source),
            answerAudioSource: card.answerAudioSource, masteryLevel: card.masteryLevel,
            variantGroupId: card.variantGroupId, variantStatus: card.variantStatus,
            clozeTargetId: card.clozeTargetId, requiredReviewCapability: card.requiredReviewCapability,
            introductionCohortId: card.introductionCohortId, selectionPolicy: card.selectionPolicy,
            priorityUntil: card.priorityUntil, introductionAvailableAt: card.introductionAvailableAt,
            createdAt: card.createdAt, updatedAt: card.updatedAt)
    }
}
