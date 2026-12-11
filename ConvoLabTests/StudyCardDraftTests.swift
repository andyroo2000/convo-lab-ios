import XCTest
@testable import ConvoLab

final class StudyCardDraftTests: XCTestCase {
    @MainActor
    func testCreationKindsMatchDesktopCardTypesAndImageDefaults() {
        XCTAssertEqual(StudyCardCreationKind.textRecognition.cardType, .recognition)
        XCTAssertEqual(StudyCardCreationKind.audioRecognition.cardType, .recognition)
        XCTAssertEqual(StudyCardCreationKind.productionText.cardType, .production)
        XCTAssertEqual(StudyCardCreationKind.productionImage.cardType, .production)
        XCTAssertEqual(StudyCardCreationKind.cloze.cardType, .cloze)
        XCTAssertEqual(StudyCardCreationKind.textRecognition.defaultImagePlacement, .none)
        XCTAssertEqual(StudyCardCreationKind.audioRecognition.defaultImagePlacement, .none)
        XCTAssertEqual(StudyCardCreationKind.productionText.defaultImagePlacement, .none)
        XCTAssertEqual(StudyCardCreationKind.productionImage.defaultImagePlacement, .prompt)
        XCTAssertEqual(StudyCardCreationKind.cloze.defaultImagePlacement, .both)
    }

    @MainActor
    func testImageProductionRequiresAPromptBeforePreparation() {
        var draft = StudyCardDraft(cardType: .production)
        draft.isMediaLedPrompt = true
        draft.answerExpression = "会社"
        draft.imagePlacement = .prompt

        XCTAssertTrue(draft.isValid)
        XCTAssertFalse(draft.isValid(for: .productionImage))

        draft.imagePrompt = "A Japanese company office"

        XCTAssertTrue(draft.isValid(for: .productionImage))
        XCTAssertTrue(StudyCardCreationKind.productionImage.needsPreparation(hasPhoto: false))
        XCTAssertFalse(draft.isValid(for: .productionImage, hasStagedPhoto: true))
        draft.cueText = "Say where you work"
        XCTAssertTrue(draft.isValid(for: .productionImage, hasStagedPhoto: true))
        XCTAssertFalse(StudyCardCreationKind.productionImage.needsPreparation(hasPhoto: true))
        draft.imagePlacement = .answer
        XCTAssertFalse(draft.isValid(for: .productionImage))
    }

    @MainActor
    func testClozeDraftReadsAndWritesTypeSpecificFieldsWhilePreservingMedia() {
        let card = makeCard(
            cardType: "cloze",
            prompt: .object([
                "clozeText": .string("毎日{{c1::勉強する}}。"),
                "clozeHint": .string("daily habit"),
                "cueImage": media("/media/prompt.png"),
            ]),
            answer: .object([
                "restoredText": .string("毎日勉強する。"),
                "restoredTextReading": .string("毎日[まいにち]勉強[べんきょう]する。"),
                "meaning": .string("I study every day."),
                "notes": .string("Keep going."),
                "answerAudio": media("/media/answer.mp3"),
            ])
        )

        var draft = StudyCardDraft(card: card)
        XCTAssertEqual(draft.cardType, .cloze)
        XCTAssertEqual(draft.cueText, "毎日{{c1::勉強する}}。")
        XCTAssertEqual(draft.answerExpression, "毎日勉強する。")

        draft.answerMeaning = "Study every day."
        let prompt = draft.prompt(merging: card.prompt)
        let answer = draft.answer(merging: card.answer)

        XCTAssertEqual(prompt["cueImage"], card.prompt["cueImage"])
        XCTAssertEqual(answer["answerAudio"], card.answer["answerAudio"])
        XCTAssertEqual(answer["meaning"]?.stringValue, "Study every day.")
        XCTAssertEqual(
            answer["restoredTextReading"]?.stringValue,
            "毎日[まいにち]勉強[べんきょう]する。"
        )
    }

    @MainActor
    func testEditingResolvedClozeHintMakesNewHintVisible() {
        let card = makeCard(
            cardType: "cloze",
            prompt: .object([
                "clozeText": .string("毎日{{c1::勉強する}}。"),
                "clozeHint": .string("old manual hint"),
                "clozeResolvedHint": .string("old resolved hint"),
            ]),
            answer: .object([
                "restoredText": .string("毎日勉強する。"),
                "meaning": .string("I study every day."),
            ])
        )
        var draft = StudyCardDraft(card: card)
        XCTAssertEqual(draft.cueMeaning, "old resolved hint")
        let untouchedPrompt = draft.prompt(merging: card.prompt)
        XCTAssertEqual(untouchedPrompt["clozeHint"], .string("old manual hint"))
        XCTAssertEqual(untouchedPrompt["clozeResolvedHint"], .string("old resolved hint"))

        draft.cueMeaning = "new hint"
        let prompt = draft.prompt(merging: card.prompt)
        let updated = StudyCard(
            id: card.id,
            noteId: card.noteId,
            cardType: card.cardType,
            prompt: prompt,
            answer: card.answer,
            state: card.state,
            answerAudioSource: card.answerAudioSource,
            createdAt: card.createdAt,
            updatedAt: card.updatedAt
        )

        XCTAssertEqual(prompt["clozeHint"], .string("new hint"))
        XCTAssertEqual(prompt["clozeResolvedHint"], .null)
        XCTAssertEqual(updated.presentation.front.supportingText, "new hint")
    }

    @MainActor
    func testClozeDraftRequiresCompleteCanonicalMarkup() {
        var draft = StudyCardDraft(cardType: .cloze)
        draft.answerExpression = "毎日勉強する。"

        draft.cueText = "毎日勉強する。"
        XCTAssertFalse(draft.hasCanonicalClozeMarkup)
        XCTAssertFalse(draft.isValid)

        draft.cueText = "毎日{{c1::勉強する"
        XCTAssertFalse(draft.hasCanonicalClozeMarkup)
        XCTAssertFalse(draft.isValid)

        draft.cueText = "毎日{{c1::勉強する}}。"
        XCTAssertTrue(draft.hasCanonicalClozeMarkup)
        XCTAssertTrue(draft.isValid)
        XCTAssertNil(draft.prompt()["clozeResolvedHint"])
    }

    @MainActor
    func testProductionDraftPreservesServerManagedPayloadAndClearsOptionalText() {
        let card = makeCard(
            cardType: "production",
            prompt: .object([
                "cueText": .string("会社"),
                "cueReading": .string("会社[かいしゃ]"),
                "cueMeaning": .string("company"),
                "cueAudio": media("/media/prompt.mp3"),
            ]),
            answer: .object([
                "expression": .string("会社で働く。"),
                "expressionReading": .string("会社[かいしゃ]で働[はたら]く。"),
                "meaning": .string("Work at a company."),
            ])
        )

        var draft = StudyCardDraft(card: card)
        draft.cueMeaning = ""
        draft.sentenceJapanese = "会社で毎日働く。"
        let prompt = draft.prompt(merging: card.prompt)
        let answer = draft.answer(merging: card.answer)

        XCTAssertEqual(draft.cardType, .production)
        XCTAssertEqual(prompt["cueMeaning"], .null)
        XCTAssertEqual(prompt["cueAudio"], card.prompt["cueAudio"])
        XCTAssertEqual(answer["sentenceJp"]?.stringValue, "会社で毎日働く。")
    }

    @MainActor
    func testMediaLedDraftKeepsPromptAudioAndReadingWithoutAddingEmptyFields() {
        for type in ["recognition", "production"] {
            let card = makeCard(
                cardType: type,
                prompt: .object([
                    "cueAudio": media("/media/prompt.mp3"),
                    "cueReading": .string("続[つづ]けています"),
                ]),
                answer: .object(["expression": .string("続けています")])
            )
            let draft = StudyCardDraft(card: card)
            XCTAssertTrue(draft.isMediaLedPrompt)
            XCTAssertEqual(draft.isAudioLedPrompt, type == "recognition")
            XCTAssertTrue(draft.isValid)
            XCTAssertEqual(draft.prompt(merging: card.prompt), card.prompt)
        }
    }

    @MainActor
    func testImageLedProductionKeepsVisibleLabelAndAllowsEmptyCueText() {
        let card = makeCard(
            cardType: "production",
            prompt: .object([
                "cueImage": media("/media/prompt.png"),
                "cueMeaning": .string("名詞"),
            ]),
            answer: .object([
                "expression": .string("教材"),
                "meaning": .string("study materials"),
            ])
        )

        let draft = StudyCardDraft(card: card)
        let prompt = draft.prompt(merging: card.prompt)

        XCTAssertTrue(draft.isMediaLedPrompt)
        XCTAssertFalse(draft.isAudioLedPrompt)
        XCTAssertTrue(draft.isValid)
        XCTAssertEqual(prompt["cueMeaning"], .string("名詞"))
        XCTAssertEqual(prompt["cueImage"], card.prompt["cueImage"])
    }

    @MainActor
    func testDraftPreservesUnexpectedNonStringKnownFieldsWhenUntouched() {
        let card = makeCard(
            cardType: "recognition",
            prompt: .object([
                "cueText": .string("教材"),
                "cueMeaning": .array([.string("unexpected")]),
            ]),
            answer: .object([
                "expression": .string("教材"),
                "meaning": .string("study materials"),
                "notes": .object(["legacy": .bool(true)]),
            ])
        )

        let draft = StudyCardDraft(card: card)

        XCTAssertEqual(
            draft.prompt(merging: card.prompt)["cueMeaning"],
            card.prompt["cueMeaning"]
        )
        XCTAssertEqual(
            draft.answer(merging: card.answer)["notes"],
            card.answer["notes"]
        )
    }

    @MainActor
    func testAnswerAudioSettingsRoundTripAndDefaultToDesktopVoice() {
        let existing = makeCard(
            cardType: "cloze",
            prompt: .object(["clozeText": .string("{{c1::会社}}です。")]),
            answer: .object([
                "restoredText": .string("会社です。"),
                "answerAudioVoiceId": .string(
                    "fishaudio:875668667eb94c20b09856b971d9ca2f"
                ),
                "answerAudioTextOverride": .string("かいしゃ"),
            ])
        )
        var draft = StudyCardDraft(card: existing)

        XCTAssertEqual(
            draft.answerAudioVoiceId,
            "fishaudio:875668667eb94c20b09856b971d9ca2f"
        )
        XCTAssertEqual(draft.answerAudioTextOverride, "かいしゃ")

        draft.answerAudioTextOverride = ""
        let answer = draft.answer(merging: existing.answer)
        XCTAssertEqual(
            answer["answerAudioVoiceId"],
            .string("fishaudio:875668667eb94c20b09856b971d9ca2f")
        )
        XCTAssertEqual(answer["answerAudioTextOverride"], .null)

        XCTAssertEqual(
            StudyCardDraft().answerAudioVoiceId,
            StudyAnswerVoice.defaultVoice.id
        )
    }

    @MainActor
    func testImagePlacementMovesOneImageBetweenCardFaces() {
        let image = media("/media/company.webp")
        let card = makeCard(
            cardType: "recognition",
            prompt: .object([
                "cueText": .string("会社"),
                "cueImage": image,
            ]),
            answer: .object([
                "expression": .string("会社"),
                "meaning": .string("company"),
            ])
        )
        var draft = StudyCardDraft(card: card)

        XCTAssertEqual(draft.imagePlacement, .prompt)
        XCTAssertEqual(draft.currentImage, image)
        XCTAssertEqual(
            draft.imagePrompt,
            "A clear natural real-world image representing 会社 (company)."
        )

        draft.imagePlacement = .both
        XCTAssertEqual(draft.prompt(merging: card.prompt)["cueImage"], image)
        XCTAssertEqual(draft.answer(merging: card.answer)["answerImage"], image)

        draft.imagePlacement = .answer
        XCTAssertEqual(draft.prompt(merging: card.prompt)["cueImage"], .null)
        XCTAssertEqual(draft.answer(merging: card.answer)["answerImage"], image)

        draft.imagePlacement = .none
        XCTAssertEqual(draft.prompt(merging: card.prompt)["cueImage"], .null)
        XCTAssertNil(draft.answer(merging: card.answer)["answerImage"])
    }

    @MainActor
    func testUntouchedSavePreservesIndependentFrontAndBackImages() {
        let frontImage = media("/media/front.webp")
        let backImage = media("/media/back.webp")
        let card = makeCard(
            cardType: "recognition",
            prompt: .object([
                "cueText": .string("会社"),
                "cueImage": frontImage,
            ]),
            answer: .object([
                "expression": .string("会社"),
                "meaning": .string("company"),
                "answerImage": backImage,
            ])
        )
        var draft = StudyCardDraft(card: card)
        draft.answerMeaning = "a business"

        XCTAssertEqual(draft.imagePlacement, .both)
        XCTAssertEqual(draft.prompt(merging: card.prompt)["cueImage"], frontImage)
        XCTAssertEqual(draft.answer(merging: card.answer)["answerImage"], backImage)

        // An explicit placement change opts into the desktop single-image model.
        draft.imagePlacement = .prompt
        XCTAssertEqual(draft.prompt(merging: card.prompt)["cueImage"], frontImage)
        XCTAssertEqual(draft.answer(merging: card.answer)["answerImage"], .null)

        // Choosing the back face keeps the image that was already on that face.
        draft = StudyCardDraft(card: card)
        draft.imagePlacement = .answer
        XCTAssertEqual(draft.prompt(merging: card.prompt)["cueImage"], .null)
        XCTAssertEqual(draft.answer(merging: card.answer)["answerImage"], backImage)
        XCTAssertTrue(draft.isReplacingIndependentFaceImages)

        draft.imagePlacement = .both
        XCTAssertEqual(draft.prompt(merging: card.prompt)["cueImage"], frontImage)
        XCTAssertEqual(draft.answer(merging: card.answer)["answerImage"], frontImage)

        draft.reconcileImages(promptImage: frontImage, answerImage: backImage)
        XCTAssertEqual(draft.imagePlacement, .both)
        XCTAssertTrue(draft.hasIndependentFaceImages)
        XCTAssertFalse(draft.isReplacingIndependentFaceImages)
        XCTAssertEqual(draft.prompt(merging: card.prompt)["cueImage"], frontImage)
        XCTAssertEqual(draft.answer(merging: card.answer)["answerImage"], backImage)
    }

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
    func testListenRoundTripPlaysPromptOnlyAudioWithoutLeakingTheAnswer() {
        let card = makeCard(
            cardType: "recognition",
            prompt: .object(["cueAudio": media("/listen.mp3")]),
            answer: .object(["expression": .string("聞く"), "expressionReading": .string("聞[き]く")])
        )
        let draft = StudyCardDraft(card: card)
        let mode = StudyCardCreationKind.practice(for: draft)
        XCTAssertEqual(mode, .audioRecognition)
        let saved = CardEditorInputs(draft: draft, kind: mode).prepared(draft, kind: mode)
        let updated = StudyCardEditorProjection.updating(card, with: saved, at: .now).card
        let front = CardEditorFrontPreview.front(for: saved, editing: card)
        XCTAssertEqual(updated.prompt, card.prompt)
        XCTAssertNil(updated.answer["answerAudio"])
        XCTAssertTrue(updated.shouldAutoplayPromptAudio)
        XCTAssertEqual(front.audioURL?.path, "/listen.mp3")
        XCTAssertEqual(front.audioURL, updated.presentation.back.audioURL)
        XCTAssertNil(front.heading)
        XCTAssertNil(front.supportingText)
    }

    @MainActor
    func testImageFrontAcceptsArbitraryTextAndPreservesPartOfSpeech() {
        let card = makeCard(
            cardType: "production",
            prompt: .object(["cueImage": media("/front.png"), "cueMeaning": .string("動詞")]),
            answer: .object(["expression": .string("歩く"), "meaning": .string("walk")])
        )
        let draft = StudyCardDraft(card: card)
        let mode = StudyCardCreationKind.practice(for: draft)
        XCTAssertEqual(mode, .productionImage)
        var fields = CardEditorInputs(draft: draft, kind: mode)
        fields.image.text = "Use the past tense."
        let image = fields.prepared(draft, kind: mode)
        let front = CardEditorFrontPreview.front(for: image, editing: card)
        XCTAssertEqual(front.imageURL, card.rawPromptImageURL)
        XCTAssertEqual(front.heading, fields.image.text)
        XCTAssertEqual(front.supportingText, "動詞")
        fields.image.text = ""
        XCTAssertEqual(fields.prepared(draft, kind: mode).prompt(merging: card.prompt), card.prompt)
    }

    @MainActor
    func testAddingImageHintDoesNotExposeHiddenMeaning() {
        var draft = StudyCardDraft(cardType: .production)
        draft.imagePlacement = .prompt
        draft.currentImage = media("/front.jpg")
        draft.answerExpression = "食べる"
        draft.answerMeaning = "eat"
        draft.cueMeaning = draft.answerMeaning
        var fields = CardEditorInputs(draft: draft, kind: .productionImage)
        fields.image.text = "What is she doing?"
        let saved = fields.prepared(draft, kind: .productionImage)
        let front = CardEditorFrontPreview.front(for: saved, editing: nil)
        XCTAssertEqual(front.heading, fields.image.text)
        XCTAssertNil(front.supportingText)
        XCTAssertEqual(saved.answerMeaning, "eat")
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
    func testClozeEditRestoresAnswerAndKeepsReadingHintExtensionsAndDailyAudioTarget() {
        let prompt: JSONValue = .object([
            "clozeText": .string("傘を{{c1::持つ}}。"),
            "clozeAnswerText": .string("持つ"),
            "clozeHint": .string("verb"),
            "source": .number(17),
        ])
        let card = makeCard(cardType: "cloze", prompt: prompt, answer: .object(["restoredText": .string("傘を持つ。")]))
        var draft = StudyCardDraft(card: card)
        var fields = CardEditorInputs(draft: draft, kind: .cloze)
        XCTAssertEqual(fields.sentence, "傘を[持つ]。")
        fields.sentence = "傘を[持った]。"
        draft.answerReading = "傘[かさ]を持[も]った。"
        let saved = fields.prepared(draft, kind: .cloze)
        let updated = saved.prompt(merging: prompt)
        XCTAssertEqual(updated["clozeAnswerText"], .string("持った"))
        XCTAssertEqual(updated["source"], .number(17))
        XCTAssertEqual(saved.answerExpression, "傘を持った。")
        let front = CardEditorFrontPreview.front(for: saved, editing: card)
        XCTAssertEqual(front.heading, "傘[かさ]を[...]。")
        XCTAssertEqual(front.supportingText, "verb")
    }

    @MainActor
    private func makeCard(
        cardType: String,
        prompt: JSONValue,
        answer: JSONValue
    ) -> StudyCard {
        StudyCard(
            id: "01J000000000000000000000DR",
            noteId: nil,
            cardType: cardType,
            prompt: prompt,
            answer: answer,
            state: .init(
                dueAt: nil,
                introducedAt: nil,
                failedAt: nil,
                queueState: "new",
                scheduler: nil,
                source: .object([:])
            ),
            answerAudioSource: "generated",
            createdAt: .now,
            updatedAt: .now
        )
    }

    private func media(_ url: String) -> JSONValue {
        .object([
            "url": .string(url),
            "filename": .string(URL(string: url)?.lastPathComponent ?? "media"),
        ])
    }
}
