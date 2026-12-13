import XCTest

final class JournalTutorUITests: XCTestCase {
    @MainActor
    func testTutorChoicePersistsAndDoesNotReassignAnOlderQuestion() {
        let app = openEntry()
        for _ in 0..<3 { app.swipeUp() }
        let hana = app.buttons["Hana"]
        XCTAssertTrue(hana.waitForExistence(timeout: 5))
        hana.tap()
        let portrait = app.images["Hana, your tutor"]
        XCTAssertTrue(portrait.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["What kind of movie was it?"].exists)
        let listen = app.buttons["Listen question"]
        XCTAssertTrue(listen.exists)
        XCTAssertEqual(listen.frame.midY, app.buttons["Show English"].frame.midY, accuracy: 2)
        XCTAssertFalse(app.sliders["question audio position"].exists)
        XCTAssertFalse(app.buttons["Pause question"].exists)
        let contents = app.buttons["Contents"]
        XCTAssertLessThan(contents.frame.height, 50)
        XCTAssertTrue(contents.isHittable)
        for _ in 0..<4 { app.swipeDown() }
        capture(app, "Generous Journal with illustrated tutor")
        XCTAssertFalse(app.buttons["JournalTutor"].exists)
        app.buttons["app-account-menu"].tap()
        app.buttons["JournalTutor"].tap()
        let ren = app.buttons["Ren"]
        XCTAssertTrue(ren.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Tutor preferences"].exists)
        XCTAssertTrue(app.buttons["Hana"].isSelected)
        XCTAssertTrue(app.buttons["Balanced"].isSelected)
        XCTAssertTrue(app.buttons["Gentle"].isHittable)
        XCTAssertTrue(app.buttons["Thorough"].isHittable)
        XCTAssertFalse(app.staticTexts["Ren"].exists)
        capture(app, "Tutor preferences before changing either setting")
        ren.tap()
        app.buttons["Gentle"].tap()
        XCTAssertTrue(app.buttons["Gentle"].isSelected)
        app.buttons["Thorough"].tap()
        XCTAssertTrue(ren.isSelected)
        let close = app.buttons["Close tutor preferences"]
        XCTAssertTrue(close.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        close.tap()
        XCTAssertTrue(portrait.waitForExistence(timeout: 5))
        app.buttons["app-account-menu"].tap()
        let menu = app.buttons["JournalTutor"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertEqual(menu.label, "Tutor preferences")
        let saved = NSPredicate(format: "value == %@", "Ren · Thorough")
        wait(for: [expectation(for: saved, evaluatedWith: menu)], timeout: 5)
        XCTAssertLessThan(menu.frame.height, 66)
        capture(app, "Tutor preferences in the account menu")
        menu.tap()
        XCTAssertTrue(ren.waitForExistence(timeout: 5))
        XCTAssertTrue(ren.isSelected)
        XCTAssertTrue(app.buttons["Thorough"].isSelected)
        XCTAssertFalse(app.staticTexts["Ren (M)"].exists)
        capture(app, "Saved tutor preferences")
    }
    @MainActor
    func testWritingOnTutorReplyPaperUsesSelectedJapaneseInput() {
        let app = openEntry(arguments: ["-journal-keyboard-keep", "-journal.keyboard.mode", "builtIn"])
        let tutor = app.buttons["Hana"]
        for _ in 0..<4 where !tutor.isHittable { app.swipeUp() }
        tutor.tap()
        let answer = app.textViews["Your answer"]
        for _ in 0..<5 where !answer.isHittable { app.swipeUp() }
        XCTAssertTrue(answer.isHittable)
        app.swipeUp()
        capture(app, "Tutor response notebook")
        answer.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        answer.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Saved unfinished reply".count))
        let candidates = app.collectionViews["JournalCandidates"]
        XCTAssertTrue(candidates.waitForExistence(timeout: 8))
        answer.typeText("kazokuto")
        XCTAssertTrue(candidates.cells.firstMatch.waitForExistence(timeout: 30))
        capture(app, "Writing a Japanese tutor response")
        answer.typeText("\n")
        XCTAssertEqual(answer.value as? String, "かぞくと")
        app.buttons["Hide keyboard"].tap()
        app.buttons["app-account-menu"].tap()
        XCTAssertTrue(app.buttons["JournalKeyboard"].waitForExistence(timeout: 5))
        capture(app, "Paper account menu")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["SettingsClose-Settings"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    private func openEntry(arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "mode-navigation", "-AppleInterfaceStyle", "Light", "-journal.typography.font", "klee", "-journal.typography.size", "20"]
        app.launchArguments += arguments
        app.launchArguments += ["-journal-saved-answer-fixture"]
        app.launchEnvironment["JOURNAL_FIXTURE_AVATARS"] = ProcessInfo.processInfo.environment["JOURNAL_FIXTURE_AVATARS"]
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
}
