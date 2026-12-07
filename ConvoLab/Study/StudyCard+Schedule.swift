import Foundation

extension StudyCard {
    /// Keep a pending local schedule while accepting authoritative content and routing metadata.
    func preservingSchedule(from local: StudyCard) -> StudyCard {
        StudyCard(id: id, syncId: syncId, noteId: noteId, revision: revision, cardType: cardType,
            prompt: prompt, answer: answer, serverPresentation: serverPresentation, state: local.state,
            answerAudioSource: answerAudioSource, masteryLevel: local.masteryLevel,
            variantGroupId: variantGroupId, variantStatus: variantStatus,
            clozeTargetId: clozeTargetId, requiredReviewCapability: requiredReviewCapability,
            introductionCohortId: introductionCohortId, selectionPolicy: selectionPolicy,
            priorityUntil: priorityUntil, introductionAvailableAt: introductionAvailableAt,
            createdAt: createdAt, updatedAt: local.updatedAt)
    }
}
