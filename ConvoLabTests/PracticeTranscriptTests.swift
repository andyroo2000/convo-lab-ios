import XCTest
@testable import ConvoLab

final class PracticeTranscriptTests: XCTestCase {
    private let answer = PracticeTurn(id: "answer", role: "learner", kind: "answer", text: "行きました。", blocks: [], segments: [])

    func testCorrectTurnAnchorsLearnerBubbleAndLeavesNextQuestionVisible() throws {
        let correct = try decodeReceipt(extraField: #", "reinforcement":" に marks the destination. ""#)
        let question = PracticeTurn(id: "q2", role: "tutor", kind: "question", text: "Where next?", blocks: [], segments: [])
        let rows = PracticeTranscriptRow.rows(for: [answer, correct, question])
        XCTAssertEqual(rows.map(\.id), ["answer", "q2"])
        XCTAssertEqual(rows.first?.turn.text, answer.text)
        XCTAssertNil(rows.first?.note)
        XCTAssertNotNil(rows.first?.reaction)
        XCTAssertEqual(rows.last?.note, "That’s right, に marks the destination.")
        XCTAssertTrue(rows.last?.needsCue == true)
        XCTAssertEqual(rows.last?.turn.text, "Where next?")
        XCTAssertEqual(PracticeTranscriptRow.scrollTarget(for: [answer, correct, question]), "answer")
    }

    func testAcceptedAnswersWithoutANoteStillGetAReaction() throws {
        for field in ["", #", "reinforcement":null"#, #", "reinforcement":" ""#] {
            let correct = try decodeReceipt(extraField: field)
            let rows = PracticeTranscriptRow.rows(for: [answer, correct])
            XCTAssertEqual(rows.map(\.id), ["answer"])
            XCTAssertNotNil(rows.first?.reaction)
            XCTAssertNil(rows.first?.note)
        }
    }

    func testFeedbackAndUnpairedReceiptsKeepTheirOwnBubbles() throws {
        let feedback = PracticeTurn(id: "feedback", role: "tutor", kind: "feedback", text: "Try again.", blocks: [], segments: [])
        let orphan = try decodeReceipt(extraField: "")
        let rows = PracticeTranscriptRow.rows(for: [answer, feedback, orphan])
        XCTAssertEqual(rows.map(\.id), ["answer", "feedback", "receipt"])
        XCTAssertTrue(rows.allSatisfy { $0.reaction == nil })
        XCTAssertEqual(PracticeTranscriptRow.scrollTarget(for: [answer, feedback, orphan]), "receipt")
    }

    func testWaitingNoteMovesOnlyToTheImmediateQuestionWithoutDuplicatingTheCue() throws {
        let correct = try decodeReceipt(extraField: #", "reinforcement":"Nice use of に.""#)
        let waiting = [answer, correct]
        let standalone = PracticeTranscriptRow.rows(for: waiting)
        XCTAssertEqual(standalone.last?.note, "That’s right. Nice use of に.")
        XCTAssertEqual(standalone.last?.needsCue, false)
        XCTAssertEqual(PracticeTranscriptRow.scrollTarget(for: waiting), "answer")
        let next = PracticeTurn(id: "q", role: "tutor", kind: "question", text: "Now try this one. What next?", blocks: [], segments: [])
        let ready = PracticeTranscriptRow.rows(for: waiting + [next])
        XCTAssertEqual(ready.map(\.id), ["answer", "q"])
        XCTAssertEqual(ready.last?.needsCue, false)
        XCTAssertEqual(ready.first?.reaction, standalone.first?.reaction)
        XCTAssertEqual(ready.last?.note, standalone.last?.note)
        let message = PracticeTurn(id: "msg", role: "learner", kind: "message", text: "Why?", blocks: [], segments: [])
        let separate = PracticeTranscriptRow.rows(for: waiting + [message, next])
        XCTAssertEqual(separate.map(\.id), ["answer", "receipt", "msg", "q"])
        XCTAssertNil(separate.last?.note)
    }

    func testAlreadyAffirmedNotesDoNotRepeatThePrefix() throws {
        for line in ["That’s right, に marks the destination.", "THAT'S RIGHT. Nice work."] {
            var receipt = try decodeReceipt(extraField: "")
            receipt.reinforcement = line
            XCTAssertEqual(receipt.tutorNote, line)
        }
    }

    func testCrossPlatformSequenceSurvivesReloadAndCompletion() throws {
        let turns = (1...6).flatMap { index in
            [
                PracticeTurn(id: "\(index)-answer", role: "learner", kind: "answer", text: "はい", blocks: [], segments: []),
                PracticeTurn(id: "\(index)-tutor", role: "tutor", kind: "correct", text: "正解！", blocks: [], segments: [], reinforcement: "Well done.")
            ]
        }
        let restored = try JSONDecoder().decode([PracticeTurn].self, from: JSONEncoder().encode(turns))
        let expected = ["🙌", "💕", "❤️", "💮", "💚", "💕"]
        XCTAssertEqual(PracticeTranscriptRow.rows(for: turns).compactMap(\.reaction), expected)
        XCTAssertEqual(PracticeTranscriptRow.rows(for: restored).compactMap(\.reaction), expected)
        let finished = PracticeTranscriptRow.rows(for: restored, complete: true)
        XCTAssertEqual(finished.map(\.id), ["6-answer", "6-tutor"])
        XCTAssertEqual(finished.first?.reaction, expected.last)
        XCTAssertEqual(finished.last?.note, "That’s right. Well done.")
        let next = PracticeTurn(id: "q", role: "tutor", kind: "question", text: "Another?", blocks: [], segments: [])
        XCTAssertTrue(PracticeTranscriptRow.rows(for: restored + [next], complete: true).isEmpty)
    }

    private func decodeReceipt(extraField: String) throws -> PracticeTurn {
        let json = """
        {"id":"receipt", "role":"tutor", "kind":"correct", "text":"正解[せいかい]！", "blocks":[], "segments":[]\(extraField)}
        """
        return try JSONDecoder().decode(PracticeTurn.self, from: Data(json.utf8))
    }
}
