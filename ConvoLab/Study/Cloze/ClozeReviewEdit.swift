import Foundation

/// Changing published evidence or a sibling card's revision before its grade
/// arrives would turn an ordinary review into practice. Queue both with the
/// frozen attempt, then write only content after its receipts are acknowledged.
struct ClozeReviewEdit: nonisolated Codable, Equatable, Sendable {
    enum Change: nonisolated Codable, Equatable, Sendable {
        case context(id: String, version: Int, content: ClozeContextContent)
        case sibling(id: String, revision: Int, prompt: JSONValue, answer: JSONValue)
    }

    var id = UUID()
    let targetID: String
    let attemptID: String
    let change: Change
    var rejection: String?

    var title: String {
        switch change {
        case let .context(_, _, content): content.sentence
        case let .sibling(_, _, _, answer): answer.firstNonEmptyString(for: ["expression", "restoredText", "meaning"]) ?? "Card edit"
        }
    }

    func apply(api: APIClient, token: String) async throws {
        switch change {
        case let .context(id, version, content):
            let repository = ClozeContextRepository(api: api, token: token)
            try await publish(id, version: version, content: content, repository: repository)
        case let .sibling(id, revision, prompt, answer):
            let input = UpdateStudyCardRequest(prompt: prompt, answer: answer, expectedRevision: revision)
            do {
                let _: StudyCard = try await api.request("/api/study/cards/\(id)", method: "PATCH", body: input,
                    authorizationToken: token, decodingStudyCardRevisionConflict: true)
            } catch let error as StudyCardRevisionConflictError {
                guard error.currentCard.reviewCardID == id, error.currentCard.prompt == prompt,
                      error.currentCard.answer == answer else { throw error }
            }
        }
    }

    private func publish(_ id: String, version: Int, content: ClozeContextContent, repository: ClozeContextRepository) async throws {
        do {
            _ = try await repository.change(targetID: targetID, contextID: id,
                input: .init(action: .publish, expectedVersion: version))
        } catch APIClientError.rejected(409, let message) {
            // Publication may have succeeded before a connection dropped.
            let result = try await repository.workspace(targetID: targetID)
            guard result.contexts.contains(where: { $0.id == id && $0.published == content && $0.draft == nil })
            else { throw APIClientError.rejected(status: 409, message: message) }
        }
    }

    func isConflict(_ error: any Error) -> Bool {
        if case let APIClientError.rejected(status, _) = error { return [400, 403, 404, 409, 410, 422].contains(status) }
        return error is StudyCardRevisionConflictError
    }
}

extension ClozeOfflineOutbox {
    func hasPendingEdit(targetID: String) -> Bool {
        state.edits.contains { $0.targetID == targetID && $0.rejection == nil }
    }

    func checkPendingEdit(targetID: String, kind: ClozeOfflineEvent.Kind) throws {
        if kind != .practice, hasPendingEdit(targetID: targetID) { throw ClozeProjectionError.pendingReviews }
    }

    func discardRejectedEdit(_ edit: ClozeReviewEdit) throws {
        guard edit.rejection != nil else { return }
        try update { snapshot in snapshot.edits.removeAll { $0 == edit } }
    }

    var nextReviewEdit: ClozeReviewEdit? {
        state.edits.first { $0.rejection == nil && !hasUnfinishedWork(targetID: $0.targetID) }
    }

    func requireCurrent(_ prompt: ClozeFrozenPrompt) throws {
        guard prompt.event.revealedAt != nil, state.prompts[prompt.targetID]?.event.id == prompt.event.id else {
            throw ClozeProjectionError.unavailable
        }
    }

    func queueEdit(_ change: ClozeReviewEdit.Change, for prompt: ClozeFrozenPrompt) throws {
        try requireCurrent(prompt)
        switch change {
        case let .context(id, _, _):
            guard prompt.event.contextId == id else { throw ClozeProjectionError.unavailable }
        case let .sibling(id, _, _, _):
            guard prompt.event.contextId == nil, prompt.event.cardId == id else { throw ClozeProjectionError.unavailable }
        }
        try update { snapshot in
            snapshot.edits.removeAll { $0.attemptID == prompt.event.attemptId }
            snapshot.edits.append(ClozeReviewEdit(targetID: prompt.targetID, attemptID: prompt.event.attemptId, change: change))
        }
    }

    func queueSiblingEdit(_ draft: StudyCardDraft, for prompt: ClozeFrozenPrompt) throws {
        let snapshot = try lease(prompt.leaseID).snapshot
        guard let original = snapshot.cards.first(where: { $0.id == prompt.event.cardId }),
              original.id != snapshot.productionCardId, draft.isValid else { throw ClozeProjectionError.unavailable }
        let input = StudyCardEditorProjection.updating(siblingForEditing(prompt), with: draft, at: .now).request
        try queueEdit(.sibling(id: original.id, revision: input.expectedRevision ?? original.contentRevision,
                               prompt: input.prompt, answer: input.answer), for: prompt)
    }

    func siblingForEditing(_ prompt: ClozeFrozenPrompt) -> StudyCard {
        let card = prompt.card
        let queued = state.edits.first { $0.attemptID == prompt.event.attemptId && $0.targetID == prompt.targetID }
        guard case let .sibling(id, revision, front, back) = queued?.change,
              id == prompt.event.cardId else { return card }
        return StudyCard(id: card.id, syncId: card.syncId, noteId: card.noteId, revision: revision,
            cardType: card.cardType, prompt: front, answer: back, state: card.state,
            answerAudioSource: card.answerAudioSource, createdAt: card.createdAt, updatedAt: card.updatedAt)
    }
}
