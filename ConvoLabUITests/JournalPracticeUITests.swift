import XCTest

final class JournalPracticeUITests: XCTestCase {
    @MainActor
    func testTopicsLeadToExplanationDialogueFeedbackAndBackToJournal() {
        let app = startExercise()
        XCTAssertFalse(app.textViews["Talking about past experiences"].exists)
        let answer = app.textViews["Your answer"]
        tap(answer, in: app)
        answer.typeText("omoshiroideshita")
        XCTAssertEqual(answer.value as? String, "おもしろいでした")
        tap(app.buttons["Send answer"].firstMatch, in: app)
        tap(app.buttons["Say something else"], in: app)
        XCTAssertFalse(app.staticTexts["Correct"].exists)
        let message = app.textViews["Your message"]
        tap(message, in: app)
        message.typeText("doushite")
        XCTAssertEqual(message.value as? String, "どうして")
        saveScreenshot("Follow-up draft", app: app)
        tap(app.buttons["Back to choices"].firstMatch, in: app)
        XCTAssertFalse(message.exists)
        tap(app.buttons["Say something else"], in: app)
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.value as? String, "どうして")
        tap(app.buttons["Back to choices"].firstMatch, in: app)
        XCTAssertFalse(message.exists)
        saveScreenshot("Journal practice feedback", app: app)
        tap(app.buttons["Let’s move on"], in: app)
        XCTAssertTrue(app.staticTexts["Practice finished"].waitForExistence(timeout: 5))
        tap(app.buttons["Back to Journal"], in: app)
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 5))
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
        tap(app.buttons["Skip to next point"], in: app)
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
        XCTAssertFalse(app.buttons["Let’s move on"].exists)
        answer.typeText(romanized)
        saveScreenshot("Journal practice composer", app: app)
        tap(app.buttons["Send answer"].firstMatch, in: app)
        let reaction = app.staticTexts["Correct"]
        XCTAssertTrue(reaction.waitForExistence(timeout: 8))
        XCTAssertTrue(reaction.isHittable)
        XCTAssertLessThan(reaction.frame.midX, app.frame.midX)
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

    @MainActor private func startExercise() -> XCUIApplication {
        let app = openEntry()
        tap(app.buttons["Choose practice topics"], in: app)
        let topic = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Past descriptions")).firstMatch
        tap(topic, in: app)
        XCTAssertTrue(topic.isSelected)
        XCTAssertTrue(app.buttons["Start practice"].isEnabled)
        tap(app.buttons["Start practice"], in: app)
        XCTAssertTrue(app.navigationBars["Practice"].waitForExistence(timeout: 5))
        tap(app.buttons["I understand"], in: app)
        return app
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
        for _ in 0..<6 where !element.isHittable { app.swipeUp() }
        element.tap()
    }
}
