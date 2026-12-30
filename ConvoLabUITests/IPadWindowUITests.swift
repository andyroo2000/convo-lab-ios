import XCTest

@MainActor
final class IPadWindowUITests: XCTestCase {
    func testStudySettingsAndJournalInBothOrientations() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires iPad")
        let device = XCUIDevice.shared
        let previous = device.orientation
        defer { device.orientation = previous.isValidInterfaceOrientation ? previous : .portrait }
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            device.orientation = orientation
            let app = XCUIApplication()
            app.launchArguments = ["-ui-test-fixture", "mode-navigation", "-AppleInterfaceStyle", "Light"]
            app.launch()
            maximizeWindow(app)
            let layout = orientation.isPortrait ? "Portrait" : "Landscape"
            XCTAssertEqual(app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height, orientation.isLandscape)
            exerciseScreens(app, layout: layout)
            app.terminate()
        }
    }

    func testStudySettingsAndJournalInNarrowWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires iPad")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "mode-navigation", "-AppleInterfaceStyle", "Light"]
        app.launch()
        XCTAssertTrue(app.buttons["View queue"].waitForExistence(timeout: 10))
        narrowWindow(app)
        exerciseScreens(app, layout: "Narrow")
        maximizeWindow(app)
    }

    func testRotatingCardRatingsStayCenteredWhenResizing() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires iPad")
        let device = XCUIDevice.shared
        let previous = device.orientation
        defer { device.orientation = previous.isValidInterfaceOrientation ? previous : .portrait }
        device.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "offline-review", "-ui-test-lesson-audio", "-ui-test-rotating-quiz"]
        app.launch()
        XCTAssertTrue(app.buttons["Next"].waitForExistence(timeout: 8))
        maximizeWindow(app)
        for _ in 1...3 { app.buttons["Next"].tap() }
        app.buttons["Start quiz"].tap()
        app.buttons["Reveal answer"].tap()
        XCTAssertTrue(app.buttons["Review actions"].exists)
        let window = app.windows.firstMatch
        let portrait = window.frame
        let landscape = CGRect(x: 0, y: 0, width: portrait.height, height: portrait.width)
        assertRatingsCentered(app, layout: "Portrait")
        device.orientation = .landscapeLeft
        XCTAssertTrue(window.wait(for: \.frame, toEqual: landscape, timeout: 5))
        assertRatingsCentered(app, layout: "Landscape")
        device.orientation = .portrait
        XCTAssertTrue(window.wait(for: \.frame, toEqual: portrait, timeout: 5))
        narrowWindow(app)
        defer { maximizeWindow(app) }
        assertRatingsCentered(app, layout: "Narrow")
    }

    private func assertRatingsCentered(_ app: XCUIApplication, layout: String) {
        let buttons = ["Again", "Hard", "Good", "Easy"].map { app.buttons[$0] }
        let row = buttons.reduce(CGRect.null) { $0.union($1.frame) }
        capture("Ratings", layout)
        XCTAssertEqual(row.midX, app.windows.firstMatch.frame.midX, accuracy: 2, layout)
        for button in buttons {
            XCTAssertTrue(button.isHittable)
            XCTAssertEqual(button.frame.midY, row.midY, accuracy: 2, layout)
        }
    }

    private func narrowWindow(_ app: XCUIApplication) {
        let window = app.windows.firstMatch
        if window.frame.width > 500 {
            let handle = window.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.99))
            let destination = window.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.75))
            handle.press(forDuration: 0.2, thenDragTo: destination)
        }
        let narrow = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in window.frame.width <= 500 }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [narrow], timeout: 5), .completed)
    }

    func testLandscapeJournalMenusDismissKeyboardAndKeepDraft() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires iPad")
        let device = XCUIDevice.shared
        let previous = device.orientation
        defer { device.orientation = previous.isValidInterfaceOrientation ? previous : .portrait }
        device.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "mode-navigation"]
        app.launch()
        maximizeWindow(app)
        app.buttons["app-mode-picker"].tap()
        app.buttons["app-mode-journal"].tap()
        let entry = app.textViews["Journal entry"]
        let draft = "My journal draft."
        entry.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        entry.typeText(draft)
        app.buttons["app-account-menu"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.isHittable)
        capture("Avatar-menu", "Landscape")
        settings.tap()
        app.buttons["SettingsClose-Settings"].tap()
        XCTAssertEqual(entry.value as? String, draft)

        entry.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.buttons["app-mode-picker"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["app-mode-time"].isHittable)
        app.buttons["app-mode-journal"].tap()
        XCTAssertEqual(entry.value as? String, draft)
    }

    func testSubmitWithExpandedSuggestionsInSmallPortraitWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires iPad")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "mode-navigation", "-journal-keyboard-onboarding", "-journal-clarification-fixture"]
        app.launch()
        maximizeWindow(app)
        let window = app.windows.firstMatch
        let handle = window.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.99))
        handle.press(forDuration: 0.2, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.28)))
        defer { maximizeWindow(app) }
        let resized = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in window.frame.height < 550 }, object: window)
        try XCTSkipUnless(XCTWaiter.wait(for: [resized], timeout: 5) == .completed, "Requires a small resizable iPad window")
        XCTAssertLessThan(window.frame.width, window.frame.height)
        XCTAssertLessThan(window.frame.height, 550)
        app.buttons["app-mode-picker"].tap()
        app.buttons["app-mode-journal"].tap()
        app.buttons["JournalKeyboard-builtIn"].tap()
        app.buttons["JournalKeyboardConfirm"].tap()
        let field = app.textViews["Journal entry"]
        field.tap()
        field.typeText("hon")
        app.buttons["Close"].tap()
        let resume = app.buttons["Keep writing"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        resume.tap()
        XCTAssertEqual(field.value as? String, "ほん")
        field.tap()
        field.typeText("\nkyouhatanoshikatta")
        let strip = app.collectionViews["JournalCandidates"]
        XCTAssertTrue(strip.cells["今日は楽しかった"].waitForExistence(timeout: 120))
        let submit = app.buttons["Submit"]
        XCTAssertTrue(submit.isHittable)
        XCTAssertLessThanOrEqual(submit.frame.maxY, strip.frame.minY)
        app.buttons["JournalExpandCandidates"].tap()
        XCTAssertEqual(app.buttons["JournalExpandCandidates"].value as? String, "Expanded")
        XCTAssertLessThanOrEqual(submit.frame.maxY, strip.frame.minY)
        XCTAssertTrue(submit.isHittable)
        capture("Expanded-suggestions", "Small-portrait")
        submit.tap()
        XCTAssertTrue(app.staticTexts["Who was driving?"].waitForExistence(timeout: 8))
    }

    private func maximizeWindow(_ app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let window = app.windows.firstMatch
        guard window.frame.width < springboard.frame.width - 1 else { return }
        let controls = springboard.descendants(matching: .any)["window-controls:com.cdcg.convolab"].firstMatch
        controls.tap()
        controls.buttons["Zoom-button"].tap()
        let maximized = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in window.frame.width >= springboard.frame.width - 1 }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [maximized], timeout: 5), .completed)
    }

    private func exerciseScreens(_ app: XCUIApplication, layout: String) {
        let queue = app.buttons["View queue"]
        XCTAssertTrue(queue.waitForExistence(timeout: 10))
        XCTAssertTrue(queue.isHittable)
        capture("Study", layout)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reviews,")).firstMatch.tap()
        let end = app.buttons["StudyEndSessionButton"]
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        end.tap()
        XCTAssertTrue(queue.waitForExistence(timeout: 5))
        app.buttons["app-account-menu"].tap()
        app.buttons["Settings"].tap()
        let preferences = app.buttons["SettingsChapter-Study preferences"]
        XCTAssertTrue(preferences.waitForExistence(timeout: 5))
        preferences.tap()
        XCTAssertTrue(app.steppers.firstMatch.waitForExistence(timeout: 5))
        capture("Settings", layout)
        app.buttons["SettingsClose-Settings"].tap()
        app.buttons["app-mode-picker"].tap()
        app.buttons["app-mode-journal"].tap()
        app.buttons["Contents"].tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "A movie night")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        app.buttons["Final"].tap()
        XCTAssertTrue(app.buttons["Listen corrected version"].waitForExistence(timeout: 5))
        capture("Journal", layout)
    }

    private func capture(_ screen: String, _ layout: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "\(screen)-\(layout)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
