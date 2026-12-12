#if DEBUG
import Foundation

nonisolated enum PracticeFixtureContent {
    static let entryID = "01arz3ndektsv4rrffq69g5fav"
    static let analysisID = "01arz3ndektsv4rrffq69g5faw"
    static let sessionID = "01arz3ndektsv4rrffq69g5faz"
    static let topics = [
        PracticeTopic(id: "polite", title: "Polite descriptions", kind: "error", reason: "Use a polite sentence ending."),
        PracticeTopic(id: "past", title: "Past descriptions", kind: "optional", reason: "Describe how something was.")
    ]
    static let example = PracticeBlock(speaker: "", text: "映画[えいが]はおもしろかったです。", translation: "The movie was interesting.")
    private static let exercise = PracticeExercise(format: "dialogue", instruction: "Tell your friend the movie was interesting.",
        blocks: [PracticeBlock(speaker: "A", text: "映画[えいが]はどうでしたか。", translation: "How was the movie?")])
    static func lesson(for topic: String) -> PracticeLesson {
        let teaching = topic == "polite"
            ? PracticeTeaching(title: "Talking politely", explanation: "Add です after かった to make the description polite.", examples: [example])
            : PracticeTeaching(title: "Talking about past experiences", explanation: "For an い-adjective, replace the final い with かったです to describe a past experience.", examples: [example])
        return PracticeLesson(teaching: teaching, exercise: exercise)
    }
    static let question = PracticeTurn(id: "question", role: "tutor", kind: "question", text: exercise.instruction, blocks: exercise.blocks, segments: [])
    static let feedback = PracticeTurn(id: "feedback", role: "tutor", kind: "feedback", text: "Use おもしろかったです to describe how the movie was.", blocks: [example], segments: [])
    static let clarification = PracticeTurn(id: "clarification", role: "tutor", kind: "message", text: "The ending changes because you are describing a past experience.", blocks: [example], segments: [])
}
#endif
