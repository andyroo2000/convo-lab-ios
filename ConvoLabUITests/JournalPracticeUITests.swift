import XCTest

final class JournalPracticeUITests: XCTestCase {
    private struct KanaSample {
        let romaji: String
        let kana: String

        static let question = KanaSample(romaji: "doushite", kana: "どうして")
        static let draft = KanaSample(romaji: "ashita", kana: "あした")
        static let casual = KanaSample(romaji: "omoshirokatta", kana: "おもしろかった")
        static let polite = KanaSample(romaji: "omoshirokattadesu", kana: "おもしろかったです")
        static let incorrect = KanaSample(romaji: "omoshiroideshita", kana: "おもしろいでした")
    }

    @MainActor
    func testTopicsLeadToExplanationDialogueFeedbackAndBackToJournal() {
        let app = startExercise()
        submitForFeedback(app)
        XCTAssertTrue(app.buttons["Finish practice"].isEnabled)
        XCTAssertEqual(app.buttons.matching(identifier: "Finish practice").count, 1)
        XCTAssertFalse(app.buttons["Next point"].exists)
        XCTAssertFalse(app.staticTexts["Correct"].exists)
        askTutor(app)
        let message = app.textViews["Your message"]
        tap(message, in: app)
        assertNoChoices(app)
        typeKana(.question, into: message)
        saveScreenshot("Follow-up draft", app: app)
        tap(app.buttons["Back to choices"].firstMatch, in: app)
        XCTAssertFalse(message.exists)
        askTutor(app)
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.value as? String, KanaSample.question.kana)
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
        XCTAssertTrue(app.buttons["Next point"].isEnabled)
        XCTAssertEqual(app.buttons.matching(identifier: "Next point").count, 1)
        XCTAssertFalse(app.buttons["Finish practice"].exists)
        tap(app.buttons["Keep practicing"], in: app)
        submitForFeedback(app)
        tap(app.buttons["Next point"], in: app)
        checkNextPoint(app, previousTurn: "Use おもしろかったです to describe how the movie was.")
    }

    @MainActor
    func testFirstCorrectAnswerUnlocksNextPointWithoutWaitingForFeedback() {
        let app = submitAcceptedAnswer(.polite, both: true)
        let next = app.buttons["Next point"]
        XCTAssertTrue(next.isEnabled)
        XCTAssertTrue(next.isHittable)
        checkUnsentAnswer(app, next: next)
        checkNextPoint(app, previousTurn: "Describe yesterday’s dinner.")
    }

    @MainActor
    func testIPadLandscapePreservesBothPoints() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires iPad")
        let device = XCUIDevice.shared
        let previous = device.orientation
        defer { device.orientation = previous.isValidInterfaceOrientation ? previous : .portrait }
        device.orientation = .landscapeLeft
        let app = submitAcceptedAnswer(.polite, both: true)
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
        tap(app.buttons["Next point"], in: app)
        checkNextPoint(app, previousTurn: "Describe yesterday’s dinner.")
        tap(app.buttons["Start exercise"], in: app)
        XCTAssertTrue(app.textViews["Your answer"].waitForExistence(timeout: 8))
        // The fixture reuses a question ID. Each point should still own its own copy.
        XCTAssertEqual(messages("Tell your friend the movie was interesting.", in: app).count, 2)
        XCTAssertEqual(messages("Does that make sense so far?", in: app).count, 2)
        saveScreenshot("Landscape second exercise", app: app)
        let first = app.textViews["Talking politely"].firstMatch
        // App-level coordinates may still be portrait after rotating an iPad window.
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: 0.38))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: 0.79))
        for _ in 0..<6 where !first.isHittable {
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        }
        XCTAssertTrue(first.isHittable)
        checkHeader(app, position: "2 / 2", title: "Past descriptions")
        saveScreenshot("Landscape scrollback to first explanation", app: app)
    }

    @MainActor private func checkUnsentAnswer(_ app: XCUIApplication, next: XCUIElement) {
        let answer = app.textViews["Your answer"]
        tap(answer, in: app)
        typeKana(.draft, into: answer)
        tap(app.buttons["Practice options"], in: app)
        tap(app.buttons["Finish for now"].firstMatch, in: app)
        tap(app.alerts.buttons["Keep writing"], in: app)
        XCTAssertEqual(answer.value as? String, KanaSample.draft.kana)
        next.tap()
        tap(app.alerts.buttons["Discard answer"], in: app)
    }

    @MainActor
    func testSwipeFromLessonEdgeReturnsToEntry() {
        let app = openEntry(withHistory: true)
        tap(app.buttons["Choose practice topics"], in: app)
        XCTAssertTrue(app.textViews["Your answer"].waitForExistence(timeout: 8))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: 0.47))
        let destination = app.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.47))
        edge.press(forDuration: 0.05, thenDragTo: destination, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.buttons["Choose practice topics"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testPinnedLessonSurvivesScrollingAndBackToEntryPreservesDraft() {
        let app = openEntry(withHistory: true)
        tap(app.buttons["Choose practice topics"], in: app)
        let answer = app.textViews["Your answer"]
        XCTAssertTrue(answer.waitForExistence(timeout: 8))
        checkHeader(app, position: "1 / 1", title: "Past descriptions")
        checkPinnedScroll(app)
        tap(answer, in: app)
        typeKana(.casual, into: answer)
        saveScreenshot("Lesson header with keyboard and draft", app: app)
        tap(app.buttons["Back to entry"], in: app)
        tap(app.buttons["Choose practice topics"], in: app)
        XCTAssertTrue(answer.waitForExistence(timeout: 8))
        XCTAssertEqual(answer.value as? String, KanaSample.casual.kana)
        checkHeader(app, position: "1 / 1", title: "Past descriptions")
    }

    @MainActor private func checkPinnedScroll(_ app: XCUIApplication) {
        let title = app.staticTexts["PracticeLessonTitle"]
        let question = app.textViews["Tell your friend the movie was interesting."].firstMatch
        XCTAssertTrue(question.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let origin = title.frame.minY
        let questionY = question.frame.minY
        app.swipeDown()
        let latest = app.buttons["Latest message"]
        XCTAssertTrue(latest.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(question.frame.minY, questionY)
        XCTAssertEqual(title.frame.minY, origin, accuracy: 2)
        XCTAssertTrue(app.buttons["Back to entry"].isHittable)
        XCTAssertTrue(app.buttons["Finish practice"].isHittable)
        saveScreenshot("Pinned header and latest message", app: app)
        latest.tap()
        XCTAssertTrue(question.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(latest.waitForNonExistence(timeout: 5))
        XCTAssertEqual(title.frame.minY, origin, accuracy: 2)
    }

    @MainActor private func checkHeader(_ app: XCUIApplication, position: String, title: String) {
        let badge = app.staticTexts["PracticeLessonPosition"]
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        XCTAssertEqual(badge.label, position)
        XCTAssertEqual(app.staticTexts["PracticeLessonTitle"].label, title)
        XCTAssertTrue(app.buttons["Back to entry"].isHittable)
        XCTAssertTrue(app.buttons["Practice options"].isHittable)
        XCTAssertFalse(app.buttons["Finish for now"].exists)
    }

    @MainActor private func submitForFeedback(_ app: XCUIApplication) {
        let answer = app.textViews["Your answer"]
        tap(answer, in: app)
        assertNoChoices(app)
        typeKana(.incorrect, into: answer)
        tap(app.buttons["Send answer"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Keep practicing"].waitForExistence(timeout: 8))
        XCTAssertFalse(answer.exists)
        XCTAssertFalse(app.buttons["Say something else"].exists)
    }

    @MainActor private func assertNoChoices(_ app: XCUIApplication) {
        for label in ["Keep practicing", "Say something else", "Start exercise"] {
            XCTAssertFalse(app.buttons[label].exists, label)
        }
    }

    @MainActor private func askTutor(_ app: XCUIApplication) {
        tap(app.buttons["Practice options"], in: app)
        tap(app.buttons["Ask your tutor"].firstMatch, in: app)
    }

    @MainActor
    func testReviewedMatchShowsConfirmationAndNextQuestionTogether() {
        let app = submitAcceptedAnswer(.polite)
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
        tap(app.buttons["Finish practice"], in: app)
        XCTAssertTrue(app.staticTexts["Practice finished"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAcceptedVariationShowsReactionWithoutNote() {
        let app = submitAcceptedAnswer(.casual)
        XCTAssertFalse(app.staticTexts["That’s right, かったです marks the polite past."].exists)
        XCTAssertFalse(app.staticTexts["Now try this one."].exists)
    }

    @MainActor private func typeKana(_ sample: KanaSample, into field: XCUIElement) {
        field.typeText(sample.romaji)
        // A slow simulator can still expose the last consonant when typeText returns.
        let converted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", sample.kana), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [converted], timeout: 5), .completed,
                       "Expected \(sample.kana), found \(field.value as? String ?? "")")
    }

    @MainActor private func submitAcceptedAnswer(
        _ sample: KanaSample, both: Bool = false
    ) -> XCUIApplication {
        let app = startExercise(both: both)
        let answer = app.textViews["Your answer"]
        tap(answer, in: app)
        XCTAssertFalse(app.buttons["Send answer"].exists)
        assertNoChoices(app)
        typeKana(sample, into: answer)
        saveScreenshot("Journal practice composer", app: app)
        tap(app.buttons["Send answer"].firstMatch, in: app)
        let reaction = app.staticTexts["Correct"]
        XCTAssertTrue(reaction.waitForExistence(timeout: 8))
        XCTAssertTrue(reaction.isHittable)
        let learner = app.textViews[sample.kana].firstMatch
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
        let screenshot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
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
        let title = both ? "Talking politely" : "Talking about past experiences"
        checkPreparation(app)
        checkLesson(app, title: title)
        checkHeader(app, position: both ? "1 / 2" : "1 / 1", title: labels[0])
        if both {
            XCTAssertTrue(app.buttons["Next point"].exists)
            XCTAssertFalse(app.buttons["Next point"].isEnabled)
        } else { XCTAssertTrue(app.buttons["Finish practice"].exists) }
        tap(app.buttons["Start exercise"], in: app)
        XCTAssertTrue(app.textViews["Your answer"].waitForExistence(timeout: 8))
        if both { XCTAssertFalse(app.buttons["Next point"].isEnabled) }
        XCTAssertTrue(app.textViews[title].exists)
        XCTAssertTrue(app.textViews["Tell your friend the movie was interesting."].exists)
        saveScreenshot("First exercise with tutor explanation", app: app)
        return app
    }

    @MainActor private func checkPreparation(_ app: XCUIApplication) {
        let loading = app.descendants(matching: .any)["PracticePreparing"].firstMatch
        XCTAssertTrue(loading.waitForExistence(timeout: 5))
        saveScreenshot("Preparing practice", app: app)
        XCTAssertFalse(app.buttons["Start practice"].exists)
        XCTAssertTrue(loading.waitForNonExistence(timeout: 8))
    }

    @MainActor private func checkNextPoint(_ app: XCUIApplication, previousTurn: String) {
        let previous = app.textViews[previousTurn].firstMatch
        XCTAssertFalse(app.descendants(matching: .any)["PracticePreparing"].firstMatch.exists)
        XCTAssertTrue(previous.exists)
        let transition = "Nice, let’s take a look at the next point."
        XCTAssertTrue(app.textViews[transition].firstMatch.waitForExistence(timeout: 12))
        saveScreenshot("Tutor introduces the next point", app: app)
        let title = "Talking about past experiences"
        checkLesson(app, title: title)
        checkHeader(app, position: "2 / 2", title: "Past descriptions")
        XCTAssertFalse(app.buttons["Next point"].exists)
        XCTAssertEqual(messages("Talking politely", in: app).count, 1)
        // Once the new notes scroll into view, earlier text views can have a null frame.
        // Check the reading order of all three messages, including the offscreen ones.
        let expected = [previousTurn, transition, title]
        let sequence = app.textViews.matching(NSPredicate(format: "value IN %@", expected))
        XCTAssertEqual(sequence.allElementsBoundByIndex.map(\.label), expected)
        let window = app.windows.firstMatch.frame
        if window.height > window.width {
            XCTAssertLessThanOrEqual(app.buttons["Start exercise"].frame.maxY, window.maxY)
        }
    }

    // UITextView also exposes paragraph children with the same label on iOS 27.
    // Only the containing message has a matching text value.
    @MainActor private func messages(_ text: String, in app: XCUIApplication) -> XCUIElementQuery {
        app.textViews.matching(NSPredicate(format: "label == %@ AND value == %@", text, text))
    }

    @MainActor private func checkLesson(_ app: XCUIApplication, title: String) {
        let explanation = app.textViews[title].firstMatch
        XCTAssertTrue(explanation.waitForExistence(timeout: 12))
        let start = app.buttons["Start exercise"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: "Start exercise").count, 1)
        let questions = messages("Does that make sense so far?", in: app)
        guard let question = questions.allElementsBoundByIndex.last else { return XCTFail("Missing tutor check-in") }
        XCTAssertLessThan(explanation.frame.maxY, question.frame.minY)
        XCTAssertLessThanOrEqual(question.frame.maxY, start.frame.minY)
        XCTAssertFalse(app.buttons["Say something else"].exists)
        XCTAssertFalse(app.textViews["Your answer"].exists)
        saveScreenshot("Explanation and tutor check-in", app: app)
    }

    @MainActor private func openEntry(withHistory: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "mode-navigation", "-journal-keyboard-keep", "-journal.keyboard.mode", "builtIn"]
        if withHistory { app.launchArguments.append("-journal-practice-history") }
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
