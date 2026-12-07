import Foundation

struct ClozeContextContent: nonisolated Codable, Equatable, Sendable {
    var sentence = ""
    var blankStart: Int?
    var blankLength: Int?
    var reading: String?
    var translation: String?
    var cue: String?
    var acceptedAnswers: [String]?
    var audioAssetID: String?
    var audioText: String?
    var audioSource: String?
    var pronunciation: String?
    var voiceID: String?
    var sourceReference: String?
    var sourceCardID: String?
    var sourceRevision: Int?

    enum CodingKeys: String, CodingKey {
        case sentence, reading, translation, cue, pronunciation
        case blankStart = "blank_start", blankLength = "blank_length"
        case acceptedAnswers = "accepted_answers", audioAssetID = "audio_asset_id"
        case audioText = "audio_text", audioSource = "audio_source", voiceID = "voice_id"
        case sourceReference = "source_reference", sourceCardID = "source_card_id", sourceRevision = "source_revision"
    }

    /// The API measures Unicode scalar offsets, not UTF-16 or grapheme clusters.
    nonisolated var blankRange: Range<Int>? {
        guard let start = blankStart, let length = blankLength,
              start >= 0, length > 0, start <= sentence.unicodeScalars.count,
              length <= sentence.unicodeScalars.count - start else { return nil }
        return start..<(start + length)
    }

    nonisolated var expectedAnswer: String? {
        guard let range = blankRange else { return nil }
        let scalars = Array(sentence.unicodeScalars)
        return String(String.UnicodeScalarView(scalars[range]))
    }

    nonisolated mutating func selectOccurrence(_ answer: String, at ordinal: Int) -> Bool {
        let source = Array(sentence.unicodeScalars)
        let needle = Array(answer.unicodeScalars)
        guard !needle.isEmpty, needle.count <= source.count, ordinal >= 0 else { return false }
        let matches = (0...(source.count - needle.count)).filter {
            source[$0..<($0 + needle.count)].elementsEqual(needle)
        }
        guard ordinal < matches.count else { return false }
        blankStart = matches[ordinal]
        blankLength = needle.count
        return true
    }
}
