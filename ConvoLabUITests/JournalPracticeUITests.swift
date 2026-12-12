import XCTest

final class JournalPracticeUITests: XCTestCase {
    @MainActor
    func testTopicsLeadToExplanationDialogueFeedbackAndBackToJournal() {
        let app = startExercise()
        submitForFeedback(app)
        XCTAssertTrue(app.buttons["Finish practice"].exists)
        XCTAssertFalse(app.buttons["Next point"].exists)
        XCTAssertFalse(app.staticTexts["Correct"].exists)
        askTutor(app)
        let message = app.textViews["Your message"]
        tap(message, in: app)
        assertNoChoices(app)
        message.typeText("doushite")
        XCTAssertEqual(message.value as? String, "どうして")
        saveScreenshot("Follow-up draft", app: app)
        tap(app.buttons["Back to choices"].firstMatch, in: app)
        XCTAssertFalse(message.exists)
        askTutor(app)
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.value as? String, "どうして")
        tap(app.buttons["Back to choices"].firstMatch, in: app)
        XCTAssertFalse(message.exists)
        saveScreenshot("Journal practice feedback", app: app)
        tap(app.buttons["Finish practice"], in: app)
        XCTAssertTrue(app.staticTexts["Practice finished"].waitForExistence(timeout: 5))
        tap(app.buttons["Back to Journal"], in: app)
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testFeedbackCanContinueOrAdvanceToTheOtherSelectedPoint() {
        let app = startExercise(both: true)
        submitForFeedback(app)
        XCTAssertTrue(app.buttons["Next point"].exists)
        XCTAssertFalse(app.buttons["Finish practice"].exists)
        tap(app.buttons["Keep practicing"], in: app)
        submitForFeedback(app)
        tap(app.buttons["Next point"], in: app)
        checkLesson(app, title: "Talking about past experiences")
    }

    @MainActor private func submitForFeedback(_ app: XCUIApplication) {
        let answer = app.textViews["Your answer"]
        tap(answer, in: app)
        assertNoChoices(app)
        answer.typeText("omoshiroideshita")
        XCTAssertEqual(answer.value as? String, "おもしろいでした")
        tap(app.buttons["Send answer"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Keep practicing"].waitForExistence(timeout: 8))
        XCTAssertFalse(answer.exists)
        XCTAssertFalse(app.buttons["Say something else"].exists)
    }

    @MainActor private func assertNoChoices(_ app: XCUIApplication) {
        for label in ["Keep practicing", "Next point", "Finish practice", "Say something else", "Start exercise"] {
            XCTAssertFalse(app.buttons[label].exists, label)
        }
    }

    @MainActor private func askTutor(_ app: XCUIApplication) {
        tap(app.buttons["Practice options"], in: app)
        tap(app.buttons["Ask your tutor"].firstMatch, in: app)
    }

    @MainActor
    func testReviewedMatchShowsConfirmationAndNextQuestionTogether() {
        let app = submitAcceptedAnswer("omoshirokattadesu")
        let note = app.staticTexts["That’s right, かったです marks the polite past."]
        let cue = app.staticTexts["Now try this one."]
        XCTAssertTrue(note.exists)
        XCTAssertTrue(cue.exists)
        XCTAssertLessThan(note.frame.maxY, cue.frame.minY)
        XCTAssertLessThan(cue.frame.maxY, app.textViews["Describe yesterday’s dinner."].firstMatch.frame.minY)
        tap(app.buttons["Practice options"], in: app)
        let ask = app.buttons["Ask your tutor"].firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Skip to next point"].exists)
        tap(ask, in: app)
        tap(app.buttons["Back to answer"].firstMatch, in: app)
        tap(app.buttons["Finish for now"], in: app)
        XCTAssertTrue(app.staticTexts["Practice finished"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAcceptedVariationShowsReactionWithoutNote() {
        let app = submitAcceptedAnswer("omoshirokatta")
        XCTAssertFalse(app.staticTexts["That’s right, かったです marks the polite past."].exists)
        XCTAssertFalse(app.staticTexts["Now try this one."].exists)
    }

    @MainActor private func submitAcceptedAnswer(_ romanized: String) -> XCUIApplication {
        let app = startExercise()
        let answer = app.textViews["Your answer"]
        tap(answer, in: app)
        XCTAssertFalse(app.buttons["Send answer"].exists)
        assertNoChoices(app)
        answer.typeText(romanized)
        let text = answer.value as? String ?? ""
        saveScreenshot("Journal practice composer", app: app)
        tap(app.buttons["Send answer"].firstMatch, in: app)
        let reaction = app.staticTexts["Correct"]
        XCTAssertTrue(reaction.waitForExistence(timeout: 8))
        XCTAssertTrue(reaction.isHittable)
        let learner = app.textViews[text].firstMatch
        XCTAssertTrue(learner.exists)
        XCTAssertLessThan(reaction.frame.midX, learner.frame.midX)
        XCTAssertFalse(app.staticTexts["いいですね！"].exists)
        XCTAssertFalse(app.textViews["正解！"].exists)
        XCTAssertTrue(app.textViews["Describe yesterday’s dinner."].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Another example, please"].exists)
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Send answer"].exists)
        saveScreenshot("Journal practice reaction", app: app)
        return app
    }

    @MainActor private func saveScreenshot(_ name: String, app: XCUIApplication) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor private func startExercise(both: Bool = false) -> XCUIApplication {
        let app = openEntry()
        tap(app.buttons["Choose practice topics"], in: app)
        XCTAssertTrue(app.navigationBars["Practice"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open practice"].exists)
        let labels = both ? ["Polite descriptions", "Past descriptions"] : ["Past descriptions"]
        for label in labels {
            let topic = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
            tap(topic, in: app)
            XCTAssertTrue(topic.isSelected)
        }
        XCTAssertTrue(app.buttons["Start practice"].isEnabled)
        tap(app.buttons["Start practice"], in: app)
        checkLesson(app, title: both ? "Talking politely" : "Talking about past experiences")
        tap(app.buttons["Start exercise"], in: app)
        XCTAssertTrue(app.textViews["Your answer"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.textViews["Talking about past experiences"].exists)
        return app
    }

    @MainActor private func checkLesson(_ app: XCUIApplication, title: String) {
        let loading = app.descendants(matching: .any)["PracticePreparing"].firstMatch
        XCTAssertTrue(loading.waitForExistence(timeout: 5))
        saveScreenshot("Preparing practice", app: app)
        XCTAssertFalse(app.buttons["Start practice"].exists)
        XCTAssertTrue(app.textViews[title].waitForExistence(timeout: 8))
        XCTAssertFalse(loading.exists)
        let start = app.buttons["Start exercise"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        let question = app.textViews["Does that make sense so far?"].firstMatch
        XCTAssertTrue(question.exists)
        XCTAssertLessThanOrEqual(question.frame.maxY, start.frame.minY)
        XCTAssertFalse(app.buttons["Say something else"].exists)
        XCTAssertFalse(app.textViews["Your answer"].exists)
        saveScreenshot("Explanation and tutor check-in", app: app)
    }

    @MainActor private func openEntry() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "mode-navigation", "-journal-keyboard-keep", "-journal.keyboard.mode", "builtIn"]
        app.launch()
        XCTAssertTrue(app.buttons["app-mode-picker"].waitForExistence(timeout: 8))
        app.buttons["app-mode-picker"].tap()
        app.buttons["app-mode-journal"].tap()
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 5))
        app.buttons["Contents"].tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "A movie night")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        return app
    }

    @MainActor private func tap(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        for _ in 0..<6 where !element.isHittable {
            if element.frame.midY < app.frame.midY { app.swipeDown() }
            else { app.swipeUp() }
        }
        element.tap()
    }
}
