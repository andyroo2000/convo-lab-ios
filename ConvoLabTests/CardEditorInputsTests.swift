import XCTest
@testable import ConvoLab

final class CardEditorInputsTests: XCTestCase {
    @MainActor
    func testReadUsesAnswerFuriganaWithoutRecreatingCueReadingOrDuplicatingSentence() throws {
        var draft = StudyCardDraft()
        draft.answerExpression = "傘を持つ"
        draft.answerReading = "傘[かさ]を持[も]つ"
        let read = CardEditorInputs(draft: draft, kind: .textRecognition).prepared(draft, kind: .textRecognition)
        XCTAssertEqual(read.prompt(), .object(["cueText": .string("傘を持つ")]))
        XCTAssertNil(read.answer()["sentenceJp"])
        let preview = CardEditorFrontPreview.front(for: read, editing: nil)
        let heading = try XCTUnwrap(preview.heading)
        XCTAssertEqual(heading, draft.answerReading)
        XCTAssertEqual(StudyRubyDocument.parse(heading, knownKanji: ["持"]).segments, [
            .ruby(base: "傘", reading: "かさ"), .text("を持つ"),
        ])
    }

    @MainActor
    func testChangingPracticeRetainsCustomCuesWithIndependentFallbacks() {
        var draft = StudyCardDraft()
        draft.answerExpression = "家"
        draft.answerMeaning = "house"
        var fields = CardEditorInputs(draft: draft, kind: .textRecognition)
        fields.read.text = "家に帰る"
        fields.read.reading = "家[いえ]に帰[かえ]る"
        fields.switchPractice(from: .textRecognition, to: .productionText, draft: &draft)
        XCTAssertEqual(fields.prepared(draft, kind: .productionText).cueText, "house")
        fields.recall.text = "Where do you live?"
        fields.switchPractice(from: .productionText, to: .textRecognition, draft: &draft)
        let read = fields.prepared(draft, kind: .textRecognition)
        XCTAssertEqual(read.cueText, "家に帰る")
        XCTAssertEqual(read.cueReading, fields.read.reading)
        XCTAssertEqual(fields.prepared(draft, kind: .audioRecognition).prompt(), .object([:]))
    }

    @MainActor
    func testSentenceBracketsAreExactIncludingRepeatedKanaAfterKanji() throws {
        let draft = StudyCardDraft()
        var fields = CardEditorInputs(draft: draft, kind: .cloze)
        fields.sentence = "三年[に]一度。三年[に]一回。"
        let cloze = fields.prepared(draft, kind: .cloze)
        XCTAssertTrue(cloze.isValid)
        XCTAssertEqual(cloze.cueText, "三年{{c1::に}}一度。三年{{c1::に}}一回。")
        XCTAssertEqual(cloze.answerExpression, "三年に一度。三年に一回。")
        XCTAssertEqual(CardEditorCloze.sentence(from: cloze.cueText), fields.sentence)
        let preview = CardEditorFrontPreview.front(for: cloze, editing: nil)
        XCTAssertEqual(preview.heading, "三年[...]一度。三年[...]一回。")
        XCTAssertEqual(try XCTUnwrap(CardEditorCloze("毎日{{c1::勉強}}。")).restored, "毎日勉強。")
    }

    @MainActor
    func testInvalidClozeCannotBeSavedOrPreviewed() {
        let draft = StudyCardDraft()
        var fields = CardEditorInputs(draft: draft, kind: .cloze)
        for input in ["", "no markers", "[]", "[  ]", "[", "]", "[a[b]]", "[a][b", "[a::b]", "{{c2::b}}"] {
            fields.sentence = input
            XCTAssertFalse(fields.hasValidSentence, input)
            XCTAssertFalse(fields.prepared(draft, kind: .cloze).isValid, input)
        }
    }

    @MainActor
    func testSwitchingFromClozeKeepsUnfinishedBracketsUntilTheJapaneseChanges() {
        var draft = StudyCardDraft()
        var fields = CardEditorInputs(draft: draft, kind: .cloze)
        fields.sentence = "傘を[持つ]。"
        fields.switchPractice(from: .cloze, to: .textRecognition, draft: &draft)
        XCTAssertEqual(draft.answerExpression, "傘を持つ。")
        fields.switchPractice(from: .textRecognition, to: .cloze, draft: &draft)
        XCTAssertEqual(fields.sentence, "傘を[持つ]。")
        fields.sentence = "傘を[持った"
        fields.switchPractice(from: .cloze, to: .textRecognition, draft: &draft)
        fields.switchPractice(from: .textRecognition, to: .cloze, draft: &draft)
        XCTAssertEqual(fields.sentence, "傘を[持った")
        XCTAssertFalse(fields.hasValidSentence)
        fields.switchPractice(from: .cloze, to: .textRecognition, draft: &draft)
        draft.answerExpression = "雨が降る。"
        fields.switchPractice(from: .textRecognition, to: .cloze, draft: &draft)
        XCTAssertEqual(fields.sentence, draft.answerExpression)
    }

    @MainActor
    func testImportedOrdinalsAndInlineHintsAreProtectedOnUnrelatedEdits() {
        var draft = StudyCardDraft(cardType: .cloze)
        draft.cueText = "{{c1::傘::object}}を{{c2::持つ}}。"
        draft.answerExpression = "傘を持つ。"
        let fields = CardEditorInputs(draft: draft, kind: .cloze)
        draft.notes = "A note"
        XCTAssertTrue(fields.usesImportedMarkup)
        XCTAssertEqual(fields.prepared(draft, kind: .cloze).cueText, draft.cueText)
    }

    @MainActor
    func testHintOnlyProductionSurvivesButAHintDoesNotMakeAReadCardValid() {
        var draft = StudyCardDraft()
        draft.answerExpression = "ねこ"
        draft.cueMeaning = "cat"
        XCTAssertFalse(draft.isValid)
        draft.cardType = .production
        let fields = CardEditorInputs(draft: draft, kind: .productionText)
        let production = fields.prepared(draft, kind: .productionText)
        XCTAssertTrue(production.isValid)
        XCTAssertEqual(CardEditorFrontPreview.front(for: production, editing: nil).supportingText, "cat")
    }
}
