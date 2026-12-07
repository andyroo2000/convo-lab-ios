import Foundation

struct ClozeSourceRetirementPlan {
    let contextID: String
    let contextVersion: Int
    let source: StudyCard
    let policyVersion: Int

    static func make(draft: ClozeContextLocalDraft, source: StudyCard, target: ClozeTarget) throws -> Self {
        guard draft.content == draft.context.draft, source.reviewCardID == draft.content.sourceCardID,
              source.revision == draft.content.sourceRevision, source.cardType == "cloze" else {
            throw ClozeRetirementError(message: "Save a copy of the current duplicate cloze before retiring it.")
        }
        guard source.clozeTargetId == nil || source.clozeTargetId == target.id,
              !target.cards.contains(where: { $0.id == source.reviewCardID && $0.kind == "production" }) else {
            throw ClozeRetirementError(message: "The source is a production anchor or belongs to another word.")
        }
        guard try ClozeLearningPolicy.decode(target.policy).enabled else {
            throw ClozeRetirementError(message: "Enable rotating reviews before retiring the source.")
        }
        return .init(contextID: draft.context.id, contextVersion: draft.context.editorVersion, source: source, policyVersion: target.policyVersion)
    }
}

@MainActor
@Observable
final class ClozeSourceRetirement {
    let editor: ClozeContextEditorSession
    var plan: ClozeSourceRetirementPlan?
    init(editor: ClozeContextEditorSession) { self.editor = editor }

    func preview() async {
        plan = nil
        await editor.perform {
            guard let draft = editor.selected, let id = draft.content.sourceCardID else { return }
            let api = editor.repository.api
            let token = editor.repository.token
            let targets: ClozeTargetsResponse = try await api.request("/api/study/cloze-pilot", authorizationToken: token)
            try editor.ensureActive()
            let response: StudyCardBatchResponse = try await api.request("/api/study/cards/batch", method: "POST",
                body: StudyCardBatchRequest(ids: [id]), authorizationToken: token)
            try editor.ensureActive()
            guard let target = targets.targets.first(where: { $0.id == editor.targetID }), response.cards.count == 1,
                  let source = response.cards.first, editor.selected?.context == draft.context else { throw APIClientError.invalidResponse }
            let prepared = try ClozeSourceRetirementPlan.make(draft: draft, source: source, target: target)
            try await editor.prepareExposure()
            try editor.store.clozeStudy.outbox.recordAuthoringExposure(targetID: editor.targetID)
            plan = prepared
        }
    }

    func publish() async {
        await editor.perform {
            guard let plan, let draft = editor.selected, draft.pendingChange == nil, draft.generation == nil,
                  draft.context.id == plan.contextID, draft.context.editorVersion == plan.contextVersion,
                  draft.content == draft.context.draft else { throw ClozeProjectionError.invalidEvent }
            try await editor.send(.init(action: .publish, expectedVersion: plan.contextVersion,
                retireSource: true, retireSameSenseConfirmed: true, expectedPolicyVersion: plan.policyVersion))
            self.plan = nil
        }
    }
}

struct ClozeRetirementError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
