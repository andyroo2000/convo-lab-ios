import SwiftUI

struct PracticeExamples: View {
    let blocks: [PracticeBlock]
    let knownKanji: Set<Character>
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                VStack(alignment: .leading, spacing: 10) {
                    PracticeText(text: (block.speaker.isEmpty ? "" : block.speaker + "： ") + block.text, knownKanji: knownKanji)
                    if !block.translation.isEmpty { PracticeText(text: block.translation, knownKanji: knownKanji) }
                }.padding(16).background(.white, in: .rect(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(PracticeStyle.blueBorder))
            }
        }
    }
}
