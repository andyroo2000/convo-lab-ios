import XCTest
@testable import ConvoLab

final class PracticeTranscriptTests: XCTestCase {
    private let answer = PracticeTurn(id: "answer", role: "learner", kind: "answer", text: "行きました。", blocks: [], segments: [])

    func testCorrectTurnAnchorsLearnerBubbleAndLeavesNextQuestionVisible() throws {
        let correct = try decodeReceipt(extraField: #", "reinforcement":" に marks the destination. ""#)
        let question = PracticeTurn(id: "q2", role: "tutor", kind: "question", text: "Where next?", blocks: [], segments: [])
        let rows = PracticeTranscriptRow.rows(for: [answer, correct, question])
        XCTAssertEqual(rows.map(\.id), ["receipt", "q2"])
        XCTAssertEqual(rows.first?.turn.text, answer.text)
        XCTAssertEqual(rows.first?.note, "に marks the destination.")
        XCTAssertNil(rows.last?.receipt)
    }

    func testAcceptedAnswersWithoutANoteStillGetAReaction() throws {
        for field in ["", #", "reinforcement":null"#, #", "reinforcement":" ""#] {
            let correct = try decodeReceipt(extraField: field)
            let rows = PracticeTranscriptRow.rows(for: [answer, correct])
            XCTAssertEqual(rows.map(\.id), ["receipt"])
            XCTAssertNotNil(rows.first?.receipt)
            XCTAssertNil(rows.first?.note)
        }
    }

    func testFeedbackAndUnpairedReceiptsKeepTheirOwnBubbles() throws {
        let feedback = PracticeTurn(id: "feedback", role: "tutor", kind: "feedback", text: "Try again.", blocks: [], segments: [])
        let orphan = try decodeReceipt(extraField: "")
        let rows = PracticeTranscriptRow.rows(for: [answer, feedback, orphan])
        XCTAssertEqual(rows.map(\.id), ["answer", "feedback", "receipt"])
        XCTAssertTrue(rows.allSatisfy { $0.receipt == nil })
    }

    private func decodeReceipt(extraField: String) throws -> PracticeTurn {
        let json = """
        {"id":"receipt", "role":"tutor", "kind":"correct", "text":"正解[せいかい]！", "blocks":[], "segments":[]\(extraField)}
        """
        return try JSONDecoder().decode(PracticeTurn.self, from: Data(json.utf8))
    }
}
