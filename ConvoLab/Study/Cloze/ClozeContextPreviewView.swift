import SwiftUI

struct ClozeContextPreviewView: View {
    let content: ClozeContextContent
    let store: StudyStore
    let play: () -> Void
    let reveal: () -> Bool
    @State private var revealed = false

    var body: some View {
        Section("Preview") {
            if revealed {
                StudyReadingHeading(text: content.reading ?? content.sentence, knownKanji: store.knownKanji)
                if let translation = content.translation { Text(translation) }
                if content.audioAssetID != nil { Button("Play sentence audio", systemImage: "speaker.wave.2", action: play) }
            } else {
                Text(maskedSentence)
                    .accessibilityLabel(maskedSentence.replacingOccurrences(of: "［　］", with: "blank"))
                if let cue = content.cue { Text(cue).font(.caption) }
            }
            Button(revealed ? "Show front" : "Reveal answer") {
                if revealed || reveal() { revealed.toggle() }
            }
        }
    }

    private var maskedSentence: String {
        guard let range = content.blankRange else { return "Select the answer occurrence to preview the front." }
        let scalars = Array(content.sentence.unicodeScalars)
        return String(String.UnicodeScalarView(scalars[..<range.lowerBound])) + "［　］"
            + String(String.UnicodeScalarView(scalars[range.upperBound...]))
    }
}
