import SwiftUI

struct PracticeExamples: View {
    let blocks: [PracticeBlock]
    let knownKanji: Set<Character>
    @Environment(\.isPracticeBubble) private var inBubble
    @Environment(\.horizontalSizeClass) private var sizeClass

    private func inset() -> CGFloat {
        inBubble && sizeClass == .compact ? 10 : 16
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                VStack(alignment: .leading, spacing: inBubble ? 6 : 10) {
                    PracticeText(text: (block.speaker.isEmpty ? "" : block.speaker + "： ") + block.text, knownKanji: knownKanji)
                    if !block.translation.isEmpty { PracticeText(text: block.translation, knownKanji: knownKanji) }
                }.padding(inset()).background(.white, in: .rect(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(PracticeStyle.blueBorder))
            }
        }
    }
}
