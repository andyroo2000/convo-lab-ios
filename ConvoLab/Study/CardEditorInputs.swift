import Foundation

extension StudyCardCreationKind {
    var editorTitle: String {
        switch self {
        case .textRecognition: "Read"
        case .audioRecognition: "Listen"
        case .cloze: "Fill in the blank"
        case .productionText: "Recall from text"
        case .productionImage: "Recall from image"
        }
    }

    func needsPreparation(hasPhoto: Bool) -> Bool {
        self == .audioRecognition || (self == .productionImage && !hasPhoto)
    }

    static func practice(for draft: StudyCardDraft) -> Self {
        switch draft.cardType {
        case .cloze: .cloze
        case .recognition: draft.isAudioLedPrompt ? .audioRecognition : .textRecognition
        case .production: draft.imagePlacement.includesPrompt ? .productionImage : .productionText
        }
    }
}

/// Practice-specific fields stay separate when switching modes. Only the
/// selected prompt participates in preview, preparation and save.
struct CardEditorInputs {
    struct Prompt {
        var text = ""
        var reading = ""
        var hint = ""
    }

    var read = Prompt()
    var recall = Prompt()
    var image = Prompt()
    var sentence = ""
    var clozeHint = ""
    private let originalCloze: String
    private var previousJapanese: String?
    private let preservesMedia: Bool
    private let hiddenImageMeaning: String

    init(draft: StudyCardDraft, kind: StudyCardCreationKind) {
        let prompt = Prompt(text: draft.cueText, reading: draft.cueReading, hint: draft.cueMeaning)
        originalCloze = kind == .cloze ? draft.cueText : ""
        preservesMedia = Self.keepsMediaPrompt(draft, kind: kind)
        hiddenImageMeaning = Self.hiddenImageMeaning(draft, kind: kind)
        switch kind {
        case .textRecognition:
            read = Self.readOverrides(prompt, draft: draft)
        case .audioRecognition:
            break
        case .productionText:
            recall = prompt
        case .productionImage:
            image = prompt
            if !hiddenImageMeaning.isEmpty { image.hint = "" }
        case .cloze:
            sentence = CardEditorCloze.sentence(from: draft.cueText)
            clozeHint = draft.cueMeaning
        }
    }

    private static func keepsMediaPrompt(_ draft: StudyCardDraft, kind: StudyCardCreationKind) -> Bool {
        draft.isMediaLedPrompt && (kind == .textRecognition || kind == .productionText)
    }

    private static func readOverrides(_ prompt: Prompt, draft: StudyCardDraft) -> Prompt {
        guard prompt.text.isEmpty || prompt.text == draft.answerExpression else { return prompt }
        let reading = prompt.reading == draft.answerReading ? "" : prompt.reading
        return Prompt(reading: reading, hint: prompt.hint)
    }

    private static func hiddenImageMeaning(_ draft: StudyCardDraft, kind: StudyCardCreationKind) -> String {
        guard kind == .productionImage, draft.cueText.isEmpty,
              !StudyCardPresentation.visualLabels.contains(draft.cueMeaning) else { return "" }
        return draft.cueMeaning
    }

    var usesImportedMarkup: Bool {
        originalCloze.contains("{{") && CardEditorCloze(originalCloze) == nil
    }

    private var unchangedCloze: Bool {
        !originalCloze.isEmpty && sentence == CardEditorCloze.sentence(from: originalCloze)
    }

    var hasValidSentence: Bool {
        unchangedCloze || CardEditorCloze(sentence) != nil
    }

    mutating func switchPractice(from old: StudyCardCreationKind, to kind: StudyCardCreationKind,
                                 draft: inout StudyCardDraft) {
        if old == .cloze {
            if let cloze = CardEditorCloze(sentence) { draft.answerExpression = cloze.restored }
            previousJapanese = draft.answerExpression
        }
        if kind == .cloze, previousJapanese != draft.answerExpression {
            sentence = draft.answerExpression
        }
        draft.cardType = kind.cardType
        draft.imagePlacement = kind.defaultImagePlacement
    }

    func prepared(_ input: StudyCardDraft, kind: StudyCardCreationKind) -> StudyCardDraft {
        var draft = input
        draft.cardType = kind.cardType
        draft.isAudioLedPrompt = kind == .audioRecognition
        draft.isMediaLedPrompt = draft.isAudioLedPrompt || kind == .productionImage || preservesMedia
        if kind == .cloze {
            applySentence(to: &draft)
        } else {
            let prompt = resolvedPrompt(draft, kind: kind)
            draft.cueText = prompt.text
            draft.cueReading = prompt.reading
            draft.cueMeaning = prompt.hint
            if kind == .productionImage {
                draft.concealedImageMeaning = displacedMeaning(for: draft)
            }
        }
        return draft
    }

    private func displacedMeaning(for draft: StudyCardDraft) -> String? {
        guard !hiddenImageMeaning.isEmpty, draft.cueMeaning != hiddenImageMeaning,
              draft.answerMeaning != hiddenImageMeaning else { return nil }
        return hiddenImageMeaning
    }

    private func applySentence(to draft: inout StudyCardDraft) {
        draft.cueMeaning = clozeHint
        // Preserve imported ordinals, inline hints and an independently
        // authored answer on unrelated edits.
        guard !unchangedCloze else { return }
        let cloze = CardEditorCloze(sentence)
        draft.cueText = cloze?.canonical ?? ""
        draft.answerExpression = cloze?.restored ?? ""
    }

    private func resolvedPrompt(_ draft: StudyCardDraft, kind: StudyCardCreationKind) -> Prompt {
        switch kind {
        case .textRecognition:
            return front(read, fallback: draft.answerExpression)
        case .productionText:
            let hintOnly = draft.cueText.isEmpty && !draft.cueMeaning.isEmpty && !recall.hint.isEmpty
            return front(recall, fallback: hintOnly ? "" : draft.answerMeaning)
        case .productionImage:
            var front = image
            if front.text.nilIfTrimmedEmpty == nil, front.hint.isEmpty {
                front.hint = hiddenImageMeaning
            }
            return front
        case .audioRecognition, .cloze:
            return Prompt()
        }
    }

    private func front(_ prompt: Prompt, fallback: String) -> Prompt {
        guard !preservesMedia, prompt.text.nilIfTrimmedEmpty == nil else { return prompt }
        return Prompt(text: fallback, reading: prompt.reading, hint: prompt.hint)
    }
}
