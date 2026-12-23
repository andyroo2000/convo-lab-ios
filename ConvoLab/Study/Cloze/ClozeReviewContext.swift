import Foundation

extension ClozeContextContent {
    var reviewSentence: String {
        guard let range = blankRange else { return sentence }
        var scalars = Array(sentence.unicodeScalars)
        scalars.insert("]", at: range.upperBound)
        scalars.insert("[", at: range.lowerBound)
        return String(String.UnicodeScalarView(scalars))
    }

    func replacingSentence(_ input: String) -> Self? {
        guard let parsed = CardEditorCloze(input), !parsed.lastTarget.contains(":") else { return nil }
        let parts = parsed.canonical.components(separatedBy: "{{c1::")
        guard parts.count == 2 else { return nil }
        var result = self
        result.sentence = parsed.restored
        result.blankStart = parts[0].unicodeScalars.count
        result.blankLength = parsed.lastTarget.unicodeScalars.count
        return result
    }

    var reviewValidationError: String? {
        guard blankRange != nil else { return "Put brackets around one answer." }
        let plain = StudyRubyDocument.parse(reading ?? "", knownKanji: []).plainText
        guard plain.filter({ !$0.isWhitespace }) == sentence.filter({ !$0.isWhitespace }) else {
            return "Update the reading to match this sentence."
        }
        guard translation?.nilIfTrimmedEmpty != nil else { return "Add a meaning." }
        guard audioAssetID != nil, audioText == sentence else { return "Generate audio for the updated sentence." }
        return nil
    }
}

extension ClozeContextEditorSession {
    // The revealed example is already exposed. Authoring previews would add
    // a second exposure and prevent the review from counting.
    func openReview(_ prompt: ClozeFrozenPrompt) async throws -> ClozeContextContent {
        try store.clozeStudy.outbox.requireCurrent(prompt)
        await load()
        try ensureActive()
        try store.clozeStudy.outbox.requireCurrent(prompt)
        guard targetID == prompt.targetID, let context = workspace?.contexts.first(where: { $0.id == prompt.event.contextId }),
              context.disabledAt == nil, context.removedAt == nil, context.revision == prompt.event.contextRevision,
              let published = context.published else { throw ClozeProjectionError.unavailable }
        selectedID = context.id
        if let local = try resumableContent(context) { return local }
        try adopt(context)
        return context.draft ?? published
    }

    private func resumableContent(_ context: ClozeEditableContext) throws -> ClozeContextContent? {
        if let change = selected?.pendingChange, change.action == .save,
           change.expectedVersion < context.editorVersion, change.content == context.draft {
            // The server acknowledged this exact draft, but the response was lost.
            return nil
        }
        if let selected, selected.pendingChange != nil || selected.generation != nil {
            guard selected.pendingChange == nil || selected.pendingChange?.action == .save else {
                throw ClozeProjectionError.pendingReviews
            }
            return selected.content
        }
        guard let selected, selected.content != (selected.context.draft ?? selected.context.published) else { return nil }
        guard selected.context.editorVersion == context.editorVersion else { throw ClozeProjectionError.pendingReviews }
        return selected.content
    }

    func saveReview(_ content: ClozeContextContent, prompt: ClozeFrozenPrompt) async throws {
        let outbox = store.clozeStudy.outbox
        try ensureActive()
        try outbox.requireCurrent(prompt)
        guard selectedID == prompt.event.contextId, content.reviewValidationError == nil else {
            throw ClozeProjectionError.unavailable
        }
        if selected?.pendingChange == nil { edit(content) }
        guard selected?.content == content else { throw APIClientError.invalidResponse }
        if selected?.pendingChange != nil || selected?.context.draft != content { await change(.save) }
        try ensureActive()
        guard error == nil, let context = selected?.context, context.revision == prompt.event.contextRevision,
              let saved = context.draft, saved.reviewValidationError == nil else { throw APIClientError.invalidResponse }
        try outbox.queueEdit(.context(id: context.id, version: context.editorVersion, content: saved), for: prompt)
    }
}
