import Foundation

enum ClozeConversionSource {
    static func context(_ card: StudyCard) throws -> ClozeConversionDefinition.Context {
        guard card.cardType == "cloze", let revision = card.revision else {
            throw ClozeConversionError(message: "Choose cloze cards with a known content revision.")
        }
        var content = try sentence(card.prompt["clozeText"]?.stringValue ?? "")
        guard let reading = card.answer.firstNonEmptyString(for: ["restoredTextReading", "expressionReading"]),
              let translation = card.answer.firstNonEmptyString(for: ["sentenceEn", "meaning"]),
              let audioID = (card.answer["answerAudio"] ?? card.prompt["cueAudio"])?["id"]?.stringValue else {
            throw ClozeConversionError(message: "Edit this card first: each context needs its complete reading, translation, and full-sentence audio.")
        }
        content.reading = reading
        content.translation = translation
        content.audioAssetID = audioID
        content.audioText = content.sentence
        content.cue = card.prompt["clozeHint"]?.stringValue
        content.voiceID = card.answer["answerAudioVoiceId"]?.stringValue
        return .init(id: ClientIdentifier.ulid().lowercased(), content: content,
            sourceCardId: card.reviewCardID.lowercased(), sourceRevision: revision)
    }

    private static func sentence(_ text: String) throws -> ClozeContextContent {
        let pattern = try NSRegularExpression(pattern: #"\{\{c\d+::([^{}:]+)(?:::[^{}]*)?\}\}"#)
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard matches.count == 1, let match = matches.first,
              let range = Range(match.range, in: text), let answerRange = Range(match.range(at: 1), in: text) else {
            throw ClozeConversionError(message: "Each source cloze must contain exactly one blank.")
        }
        let answer = String(text[answerRange])
        let restored = text.replacingCharacters(in: range, with: answer)
        guard !restored.contains("{{") else { throw ClozeConversionError(message: "Remove invalid cloze markup before converting.") }
        return .init(sentence: restored, blankStart: text[..<range.lowerBound].unicodeScalars.count,
            blankLength: answer.unicodeScalars.count)
    }

    static func label(_ card: StudyCard) -> String {
        card.answer.firstNonEmptyString(for: ["restoredText", "expression"]) ?? card.promptText
    }
}
