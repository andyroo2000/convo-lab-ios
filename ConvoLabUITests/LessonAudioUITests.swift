import XCTest

final class LessonAudioUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testLessonPlayButtonUsesCurrentCardAndStopsAtNavigationAndQuiz() {
        let app = launchLesson()
        let play = app.buttons["StudyLessonAudioButton"]
        waitForPlayback("idle", in: app)
        XCTAssertTrue(play.isEnabled)
        play.tap()
        waitForPlayback("playing:first", in: app)

        app.buttons["Next"].tap()
        waitForCard(2, in: app)
        waitForPlayback("idle", in: app)
        XCTAssertFalse(play.exists)
        app.buttons["Previous"].tap()
        waitForCard(1, in: app)
        play.tap()
        waitForPlayback("playing:first", in: app)

        app.buttons["Next"].tap()
        app.buttons["Next"].tap()
        waitForCard(3, in: app)
        waitForPlayback("idle", in: app)
        XCTAssertTrue(play.exists)
        XCTAssertTrue(play.isEnabled)
        play.tap()
        XCTAssertTrue(app.staticTexts["LessonAudioUnavailable"].waitForExistence(timeout: 5))
        waitForPlayback("idle", in: app)
        app.buttons["Next"].tap()
        waitForCard(4, in: app)
        XCTAssertTrue(play.isEnabled)
        play.tap()
        waitForPlayback("playing:last", in: app)
        XCTAssertTrue(app.staticTexts["First look"].exists)
        XCTAssertFalse(app.staticTexts["Study this batch first. The quiz contains only these cards."].exists)
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "First look study sheet"
        preview.lifetime = .keepAlways
        add(preview)
        app.buttons["Start quiz"].tap()
        XCTAssertTrue(app.buttons["Reveal answer"].waitForExistence(timeout: 5))
        let progress = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ AND value == %@", "Session progress", "0 of 4 complete"
        )).firstMatch
        XCTAssertTrue(progress.exists)
        XCTAssertFalse(app.buttons["StudyAnswerAudioButton"].exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "0 failed, 4 remaining")
        ).firstMatch.exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Flashcard prompt and session controls"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        waitForPlayback("idle", in: app)
        XCTAssertFalse(play.exists)
    }

    @MainActor
    func testFirstLookCanRetryAnImportedRecognitionClipWithoutChangingCards() {
        let app = launchLesson(retryClip: true)
        XCTAssertTrue(app.staticTexts["Imported recording"].exists)
        waitForPlayback("idle", in: app)

        let play = app.buttons["StudyLessonAudioButton"]
        play.tap()
        let unavailable = app.staticTexts["LessonAudioUnavailable"]
        XCTAssertTrue(unavailable.waitForExistence(timeout: 5))
        XCTAssertTrue(play.isEnabled)
        play.tap()
        waitForPlayback("playing:first", in: app)
        XCTAssertFalse(unavailable.exists)
        waitForCard(1, in: app)
    }

    @MainActor
    func testListenQuizCanRetryAndReuseTheLessonRecordingOnReveal() {
        let app = launchLesson(retryClip: true)
        startQuiz(in: app)
        let unavailable = app.staticTexts["StudyAudioUnavailable"]
        XCTAssertTrue(unavailable.waitForExistence(timeout: 5))
        let prompt = app.buttons["Play prompt audio"]
        XCTAssertTrue(prompt.isEnabled)
        prompt.tap()
        waitForPlayback("playing:other", in: app)
        XCTAssertFalse(unavailable.exists)
        app.buttons["Reveal answer"].tap()
        let speaker = app.buttons["StudyAnswerAudioButton"]
        XCTAssertTrue(speaker.waitForExistence(timeout: 5))
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Playing'"), object: speaker)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["Good"].isHittable)
    }

    @MainActor
    func testHardwareSpacePlaysOnlyTheVisiblePreviewCard() {
        let app = launchLesson()
        waitForPlayback("idle", in: app)
        app.typeKey(" ", modifierFlags: [])
        waitForPlayback("playing:first", in: app)
        XCTAssertTrue(app.staticTexts["First look"].exists)
        XCTAssertFalse(app.buttons["Reveal answer"].exists)

        app.buttons["Next"].tap()
        waitForCard(2, in: app)
        app.typeKey(" ", modifierFlags: [])
        waitForPlayback("idle", in: app)
        waitForCard(2, in: app)
        app.buttons["Next"].tap()
        waitForCard(3, in: app)
        app.typeKey(" ", modifierFlags: [])
        waitForPlayback("idle", in: app)
        app.buttons["Next"].tap()
        waitForCard(4, in: app)
        app.typeKey(" ", modifierFlags: [])
        waitForPlayback("playing:last", in: app)
        waitForCard(4, in: app)
    }

    @MainActor
    func testQuizAnswerSpeakerPlaysWithAccessibleGradeControls() {
        let app = openQuizAnswer()
        let speaker = app.buttons["StudyAnswerAudioButton"]
        XCTAssertTrue(speaker.waitForExistence(timeout: 5))
        XCTAssertTrue(speaker.isHittable)
        XCTAssertEqual(speaker.label, "Play answer audio")
        speaker.tap()
        waitForPlayback("playing:other", in: app)
        XCTAssertEqual(speaker.value as? String, "Playing")
        for title in ["Again", "Hard", "Good", "Easy"] {
            XCTAssertTrue(app.buttons[title].isHittable)
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Open journal flashcard answer"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testLessonAgainMovesOneCardFromRemainingToRetriesUntilItPasses() {
        let app = openQuizAnswer()
        func waitForCounts(_ failed: Int, _ remaining: Int) {
            let label = "\(failed) failed, \(remaining) remaining"
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(
                format: "label == %@", label
            )).firstMatch.waitForExistence(timeout: 8))
        }
        waitForCounts(0, 4)
        app.buttons["Again"].tap()
        waitForCounts(1, 3)
        for remaining in [2, 1, 0] {
            app.buttons["Reveal answer"].tap()
            app.buttons["Good"].tap()
            waitForCounts(1, remaining)
        }
        app.buttons["Reveal answer"].tap()
        app.buttons["Again"].tap()
        waitForCounts(1, 0)
        app.buttons["Reveal answer"].tap()
        app.buttons["Good"].tap()
        XCTAssertTrue(app.staticTexts["Lesson complete"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testFirstRotatingQuizRatingStaysSelectedUntilNextPrompt() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "offline-review", "-ui-test-lesson-audio", "-ui-test-rotating-quiz"]
        app.launch()
        waitForCard(1, in: app)
        for number in 2...4 {
            app.buttons["Next"].tap()
            waitForCard(number, in: app)
        }
        app.buttons["Start quiz"].tap()
        XCTAssertTrue(app.buttons["Reveal answer"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Review actions"].isHittable)
        XCTAssertFalse(app.staticTexts["Rotating review"].exists)
        let speaker = app.buttons["StudyAnswerAudioButton"]
        XCTAssertFalse(speaker.exists)
        app.buttons["Reveal answer"].tap()
        XCTAssertTrue(speaker.waitForExistence(timeout: 5))
        XCTAssertEqual(speaker.label, "Play answer audio")
        XCTAssertTrue(speaker.isHittable)
        XCTAssertEqual(speaker.frame.midY, app.buttons["StudyEndSessionButton"].frame.midY, accuracy: 4)
        XCTAssertFalse(app.buttons["Play audio"].exists)
        waitForPlayback("playing:rotating:1", in: app)
        speaker.tap()
        waitForPlayback("playing:rotating:2", in: app)
        XCTAssertEqual(speaker.value as? String, "Playing")
        let pencil = app.buttons["StudyAnswerEditButton"]
        XCTAssertTrue(pencil.isHittable)
        pencil.tap()
        let sentence = app.descendants(matching: .any)["card-editor-sentence"].firstMatch
        XCTAssertTrue(sentence.waitForExistence(timeout: 5))
        XCTAssertEqual(sentence.value as? String, "犬は[元気]です。")
        app.buttons["Cancel"].tap()
        let good = app.buttons["Good"]
        good.tap()
        XCTAssertTrue(good.isSelected)
        XCTAssertFalse(app.buttons["Again"].isEnabled)
        XCTAssertTrue(app.buttons["Reveal answer"].waitForExistence(timeout: 5))
        XCTAssertFalse(good.exists)
        XCTAssertFalse(speaker.exists)
        XCTAssertFalse(app.buttons["Review actions"].exists)
    }

    @MainActor
    func testRotatingMissesWaitBehindOtherCardsAndRepeatUntilPassed() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "offline-review", "-ui-test-lesson-audio", "-ui-test-rotating-quiz"]
        app.launch()
        waitForCard(1, in: app)
        for number in 2...4 {
            app.buttons["Next"].tap()
            waitForCard(number, in: app)
        }
        app.buttons["Start quiz"].tap()
        for grade in ["Again", "Good", "Good", "Good", "Again", "Good"] {
            let reveal = app.buttons["Reveal answer"]
            XCTAssertTrue(reveal.waitForExistence(timeout: 6))
            XCTAssertFalse(app.staticTexts["Lesson complete"].exists)
            reveal.tap()
            app.buttons[grade].tap()
        }
        XCTAssertTrue(app.staticTexts["Lesson complete"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testQuizGradeSurvivesLeavingTheApp() {
        let app = openQuizAnswer()
        app.buttons["Good"].tap()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["Reveal answer"].waitForExistence(timeout: 8))
        let progress = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ AND value == %@", "Session progress", "1 of 4 complete")
        )
        XCTAssertTrue(progress.firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "0 failed, 3 remaining")
        ).firstMatch.exists)
    }

    @MainActor
    func testQuizGradesRemainReachableAtLargestTextSize() {
        let app = openQuizAnswer(contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        for title in ["Again", "Hard", "Good", "Easy"] {
            XCTAssertTrue(app.buttons[title].isHittable)
        }
        XCTAssertTrue(app.buttons["StudyAnswerAudioButton"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Open journal flashcard large text"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    private func openQuizAnswer(contentSize: String? = nil) -> XCUIApplication {
        let app = launchLesson(contentSize: contentSize)
        startQuiz(in: app)
        app.buttons["Reveal answer"].tap()
        XCTAssertTrue(app.buttons["Good"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func startQuiz(in app: XCUIApplication) {
        for number in 2...4 {
            app.buttons["Next"].tap()
            waitForCard(number, in: app)
        }
        app.buttons["Start quiz"].tap()
    }

    @MainActor
    private func launchLesson(contentSize: String? = nil, retryClip: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "offline-review", "-ui-test-lesson-audio"]
        if retryClip { app.launchArguments.append("-ui-test-lesson-retry") }
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize]
        }
        app.launch()
        waitForCard(1, in: app)
        let play = app.buttons["StudyLessonAudioButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        return app
    }

    @MainActor
    private func waitForCard(_ number: Int, in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Card \(number) of 4"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func waitForPlayback(_ value: String, in app: XCUIApplication) {
        let element = app.staticTexts["LessonFixturePlayback"]
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value), object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed)
    }
}
