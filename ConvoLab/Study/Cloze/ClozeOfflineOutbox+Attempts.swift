import Foundation

struct ClozeLocalGradeResult {
    let before: StudyCard
    let after: StudyCard
    let event: ClozeOfflineEvent
    let practice: Bool
    let capped: Bool
}

extension ClozeOfflineOutbox {
    func begin(targetID: String, cardID: String, practice: Bool = false, at date: Date = .now) throws -> ClozeFrozenPrompt {
        try begin(targetID: targetID, cardID: cardID, kind: practice ? .practice : .review, at: date)
    }

    func beginLesson(targetID: String, cardID: String, at date: Date = .now) throws -> ClozeFrozenPrompt {
        try begin(targetID: targetID, cardID: cardID, kind: .lesson, at: date)
    }

    func beginLessonRetry(targetID: String, previous: ClozeOfflineEvent) throws -> ClozeFrozenPrompt {
        try begin(targetID: targetID, cardID: previous.cardId, kind: .practice, at: .now, repeating: previous)
    }

    private func begin(targetID: String, cardID: String, kind: ClozeOfflineEvent.Kind,
                       at date: Date, repeating previous: ClozeOfflineEvent? = nil) throws -> ClozeFrozenPrompt {
        let date = ISO8601Milliseconds.canonicalDate(date)
        if let existing = state.prompts[targetID] {
            guard existing.event.cardId == cardID, existing.event.kind == kind else { throw ClozeProjectionError.unavailable }
            return existing
        }
        try checkPendingEdit(targetID: targetID, kind: kind)
        guard let leaseID = state.leaseIDs[targetID] else { throw ClozeProjectionError.unavailable }
        let prepared = try lease(leaseID)
        var progress = try state.progress[leaseID] ?? ClozeLocalProgress(lease: prepared)
        if kind == .lesson, progress.cards[cardID]?.state.queueState != "new" { throw ClozeProjectionError.unavailable }
        let selection = try ClozePromptProjection.select(lease: prepared, progress: progress, cardID: cardID,
            at: date, practice: kind == .practice, practiceContextID: previous?.contextId)
        try selection.validateRetry(of: previous)
        let event = ClozeOfflineEvent(id: ClientIdentifier.ulid().lowercased(), attemptId: ClientIdentifier.ulid().lowercased(), cardId: cardID,
            contextId: selection.context?.id, contextRevision: selection.context?.revision,
            kind: kind, shownAt: date, timeZone: prepared.snapshot.target.timeZone)
        let prompt = ClozeFrozenPrompt(targetID: targetID, leaseID: leaseID, card: selection.card, event: event,
            rotationAfterGrade: selection.rotationAfterGrade, sameDayRelearning: selection.repeating,
            previousFamilyExposedAt: progress.exposures.values.map(\.exposedAt).max(), isLessonRetry: previous != nil)
        progress.expose(event, at: date, target: prepared.snapshot.target)
        try update {
            $0.progress[leaseID] = progress
            $0.prompts[targetID] = prompt
            $0.pending.append(ClozePendingUpload(targetID: targetID, leaseID: leaseID, event: event))
        }
        return prompt
    }

    func reveal(targetID: String, at date: Date = .now) throws -> ClozeFrozenPrompt {
        let date = ISO8601Milliseconds.canonicalDate(date)
        guard var prompt = state.prompts[targetID] else { throw ClozeProjectionError.unavailable }
        if prompt.event.revealedAt != nil { return prompt }
        guard date >= prompt.event.shownAt else { throw ClozeProjectionError.invalidEvent }
        let prepared = try lease(prompt.leaseID)
        guard date <= prepared.expiresAt else { throw ClozeProjectionError.unavailable }
        prompt.event = phase(prompt.event, revealedAt: date)
        try update {
            $0.prompts[targetID] = prompt
            $0.progress[prompt.leaseID]?.expose(prompt.event, at: date, target: prepared.snapshot.target)
            $0.pending.append(ClozePendingUpload(targetID: targetID, leaseID: prompt.leaseID, event: prompt.event))
        }
        return prompt
    }

    func grade(targetID: String, rating: ReviewRating, at date: Date = .now) throws -> ClozeLocalGradeResult {
        let date = ISO8601Milliseconds.canonicalDate(date)
        guard let prompt = state.prompts[targetID], let revealed = prompt.event.revealedAt,
              date >= revealed, var progress = state.progress[prompt.leaseID] else { throw ClozeProjectionError.invalidEvent }
        let prepared = try lease(prompt.leaseID)
        guard date <= prepared.expiresAt else { throw ClozeProjectionError.unavailable }
        let event = phase(prompt.event, revealedAt: revealed, reviewedAt: date, rating: rating.rawValue)
        let practice = event.kind == .practice || !progress.separated(cardID: event.cardId, at: event.shownAt)
        let projection = try projectedGrade(prompt: prompt, progress: progress, prepared: prepared, event: event, practice: practice)
        if !practice {
            progress.cards[event.cardId] = projection.card
            progress.productionRun = projection.productionRun
            progress.policy?.accept(event, role: ClozePolicyProjection.role(event.cardId, snapshot: prepared.snapshot),
                productionRun: projection.productionRun, usableContexts: prepared.snapshot.contexts.count,
                sameDayRelearning: prompt.sameDayRelearning == true, previousExposure: prompt.previousFamilyExposedAt)
            progress.rotation = prompt.rotationAfterGrade ?? progress.rotation
            progress.lastReviews[event.cardId] = .init(at: date, contextID: event.contextId)
        }
        progress.expose(event, at: date, target: prepared.snapshot.target)
        try update {
            $0.progress[prompt.leaseID] = progress
            $0.prompts.removeValue(forKey: targetID)
            $0.pending.append(ClozePendingUpload(targetID: targetID, leaseID: prompt.leaseID, event: event))
        }
        return ClozeLocalGradeResult(before: prompt.card, after: projection.card, event: event, practice: practice, capped: projection.capped)
    }

    private func projectedGrade(prompt: ClozeFrozenPrompt, progress: ClozeLocalProgress,
                                prepared: ClozePreparedLease, event: ClozeOfflineEvent, practice: Bool) throws -> ClozeGradeProjection {
        guard !practice else { return ClozeGradeProjection(card: prompt.card, productionRun: progress.productionRun, capped: false) }
        guard let card = progress.cards[event.cardId] else { throw ClozeProjectionError.unavailable }
        return try ClozeGradeProjection.apply(card: card, event: event, run: progress.productionRun,
            production: event.cardId == prepared.snapshot.productionCardId,
            usableContexts: prepared.snapshot.contexts.count, sameDayRelearning: prompt.sameDayRelearning == true)
    }

    private func phase(_ event: ClozeOfflineEvent, revealedAt: Date, reviewedAt: Date? = nil, rating: String? = nil) -> ClozeOfflineEvent {
        ClozeOfflineEvent(id: ClientIdentifier.ulid().lowercased(), attemptId: event.attemptId, cardId: event.cardId,
            contextId: event.contextId, contextRevision: event.contextRevision, kind: event.kind,
            shownAt: event.shownAt, revealedAt: revealedAt, reviewedAt: reviewedAt, rating: rating, timeZone: event.timeZone)
    }
}
