import SwiftUI

/// Render both live and earlier points with the same bubbles. Only the live
/// point has typing beats or a scroll target.
struct PracticePointIntro: View {
    let state: PracticeState
    let avatar: String?
    let knownKanji: Set<Character>
    let hasBridge: Bool
    var stage: PracticeIntroduction = .settled

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if hasBridge {
                message("Nice, let’s take a look at the next point.", motion: stage.bridgeMotion)
            }
            if stage.showsNotes, state.lesson != nil || stage.typingNotes {
                PracticeBubble(avatar: avatar, motion: stage.notesMotion) {
                    if let teaching = state.lesson?.teaching { notes(teaching) }
                }
                .id("practice-notes-\(state.topicIndex)")
                .transition(.identity)
            }
            if stage.showsPrompt, state.lesson != nil {
                message("Does that make sense so far?", motion: stage.promptMotion)
            }
        }
    }

    private func message(_ text: String, motion: PracticeBubbleMotion) -> some View {
        PracticeBubble(avatar: avatar, motion: motion) {
            PracticeText(text: text, knownKanji: knownKanji)
        }.transition(.identity)
    }

    private func notes(_ teaching: PracticeTeaching) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Point \(state.topicIndex + 1) of \(state.topicIds.count)")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color(red: 0.31, green: 0.41, blue: 0.52))
            PracticeText(text: teaching.title, knownKanji: knownKanji, heading: true)
            PracticeText(text: teaching.explanation, knownKanji: knownKanji)
            if !teaching.examples.isEmpty {
                PracticeExamples(blocks: teaching.examples, knownKanji: knownKanji)
            }
        }
    }
}
