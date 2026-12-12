import Foundation

/// Brackets in Sentence always mark blanks. Furigana belongs to the separate
/// Reading field, so even a kana particle immediately after kanji can be hidden.
struct CardEditorCloze {
    let canonical: String
    let restored: String
    let lastTarget: String

    static func sentence(from canonical: String) -> String {
        canonical.replacing(#/\{\{c1::([^{}\[\]\r\n]+)\}\}/#) {
            $0.1.contains("::") ? String($0.0) : "[\($0.1)]"
        }
    }

    init?(_ input: String) {
        let sentence = Self.sentence(from: input).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sentence.contains("{{"), !sentence.contains("}}") else { return nil }
        let pattern = #/\[([^\[\]\r\n]+)\]/#
        let matches = sentence.matches(of: pattern)
        guard let last = matches.last,
              matches.allSatisfy({ Self.isValidTarget($0.1) }) else { return nil }

        let restored = sentence.replacing(pattern) { String($0.1) }
        guard !restored.contains("["), !restored.contains("]") else { return nil }
        canonical = sentence.replacing(pattern) { "{{c1::\($0.1)}}" }
        self.restored = restored
        lastTarget = String(last.1)
    }

    private static func isValidTarget(_ target: Substring) -> Bool {
        !target.contains("::") && !target.contains("{") && !target.contains("}")
            && String(target).nilIfTrimmedEmpty != nil
    }
}
