import XCTest

@MainActor
final class JournalKeyboardUITests: XCTestCase {
    func testOnboardingRequiresChoiceAndRemembersDeviceKeyboard() {
        let app = openJournal(onboarding: true)
        let confirm = app.buttons["JournalKeyboardConfirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        XCTAssertFalse(confirm.isEnabled)
        XCTAssertFalse(app.staticTexts["Saved on this device."].exists)
        capture("Keyboard onboarding with two miniature screens")
        app.buttons["JournalKeyboard-device"].tap()
        confirm.tap()
        let field = app.textViews["Journal entry"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("My own keyboard.")
        let completed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "My own keyboard."), object: field
        )
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 5), .completed)
        XCTAssertEqual(field.value as? String, "My own keyboard.")
        XCTAssertFalse(app.staticTexts["What did you do this morning?"].exists)
        app.terminate()
        let reopened = openJournal(onboarding: false)
        XCTAssertFalse(reopened.buttons["JournalKeyboardConfirm"].exists)
        XCTAssertTrue(reopened.textViews["Journal entry"].exists)
        openSettings(reopened)
        XCTAssertTrue(reopened.buttons["JournalKeyboard-device"].isSelected)
        capture("Remembered keyboard preference")
    }

    func testBuiltInConversionCandidatesAndSwitchingKeepDraftText() {
        let app = openJournal(onboarding: true)
        XCTAssertTrue(app.buttons["JournalKeyboard-builtIn"].waitForExistence(timeout: 8))
        app.buttons["JournalKeyboard-builtIn"].tap()
        app.buttons["JournalKeyboardConfirm"].tap()
        let field = app.textViews["Journal entry"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText("kyouhatanoshikatta")
        let kanaReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "きょうはたのしかった"), object: field
        )
        XCTAssertEqual(XCTWaiter.wait(for: [kanaReady], timeout: 5), .completed)
        let candidate = app.collectionViews["JournalCandidates"].cells["今日は楽しかった"]
        XCTAssertTrue(candidate.waitForExistence(timeout: 120))
        XCTAssertEqual(field.value as? String, "きょうはたのしかった", "Suggestions must not rewrite the notebook")
        let strip = app.collectionViews["JournalCandidates"]
        XCTAssertTrue(app.buttons["Close"].isHittable)
        XCTAssertTrue(app.buttons["Submit"].isHittable)
        XCTAssertLessThanOrEqual(app.buttons["Submit"].frame.maxY, strip.frame.minY)
        capture("01 Kana stays in notebook with native candidate strip")
        let compactHeight = strip.frame.height
        app.buttons["JournalExpandCandidates"].tap()
        XCTAssertGreaterThan(strip.frame.height, compactHeight)
        XCTAssertTrue(app.buttons["Submit"].isHittable)
        XCTAssertLessThanOrEqual(app.buttons["Submit"].frame.maxY, strip.frame.minY)
        capture("Expanded candidates keep notebook actions above keyboard")
        assertPanelFitsRotationRequest(app, strip: strip)
        candidate.tap()
        XCTAssertEqual(field.value as? String, "今日は楽しかった")
        XCTAssertEqual(strip.frame.height, compactHeight)
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(field.value as? String, "今日は楽しかっ")
        field.typeText("ta\n")
        XCTAssertEqual(field.value as? String, "今日は楽しかった")
        XCTAssertFalse(app.buttons["変換"].exists)
        capture("02 Committed text with working native Delete")
        field.typeText("\name")
        let latin = strip.cells["ame"]
        XCTAssertTrue(latin.waitForExistence(timeout: 10))
        for _ in 0..<3 where !latin.isHittable { strip.swipeLeft() }
        capture("04 Kana katakana and Latin spellings in the candidate strip")
        latin.tap()
        XCTAssertEqual(field.value as? String, "今日は楽しかった\name")
        let converted = field.value as? String
        dismissKeyboard(app)
        capture("03 Notebook with Close and Submit unobstructed")
        openSettings(app)
        app.buttons["JournalKeyboard-device"].tap()
        app.buttons["JournalKeyboardConfirm"].tap()
        XCTAssertEqual(app.textViews["Journal entry"].value as? String, converted)
        openSettings(app)
        app.buttons["JournalKeyboard-builtIn"].tap()
        app.buttons["JournalKeyboardConfirm"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, converted)
        field.tap()
        field.typeText("hon")
        let pending = field.value as? String
        XCTAssertTrue(pending?.contains("ほn") == true)
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Keep writing"].waitForExistence(timeout: 5))
        app.buttons["Keep writing"].tap()
        XCTAssertEqual(field.value as? String, pending?.replacingOccurrences(of: "ほn", with: "ほん"))
    }

    func testBuiltInFinalEditingSavesAndReopensTheConvertedText() {
        let app = openJournal(onboarding: true)
        XCTAssertTrue(app.buttons["JournalKeyboard-device"].waitForExistence(timeout: 8))
        app.buttons["JournalKeyboard-device"].tap()
        app.buttons["JournalKeyboardConfirm"].tap()
        app.buttons["Contents"].tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "A movie night")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        app.buttons["Final"].tap()
        openSettings(app)
        app.buttons["JournalKeyboard-builtIn"].tap()
        app.buttons["JournalKeyboardConfirm"].tap()
        XCTAssertTrue(app.buttons["JournalKeyboardConfirm"].waitForNonExistence(timeout: 5))
        openFinalEditor(app)
        let field = app.textViews["Final text"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertTrue(app.collectionViews["JournalCandidates"].waitForExistence(timeout: 10))
        field.typeText("ohayou\n")
        let converted = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "おはよう"), object: field
        )
        XCTAssertEqual(XCTWaiter.wait(for: [converted], timeout: 5), .completed)
        let edited = field.value as? String
        dismissKeyboard(app)
        for _ in 0..<8 where !app.buttons["Save changes"].isHittable { app.swipeUp() }
        app.buttons["Save changes"].tap()
        XCTAssertTrue(app.buttons["Listen corrected version"].waitForExistence(timeout: 10))
        openFinalEditor(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, edited)
        capture("Saved final text with built-in input")
    }

    private func assertPanelFitsRotationRequest(_ app: XCUIApplication, strip: XCUIElement) {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        // Hosted simulators can ignore the orientation request. Check the actual
        // window rather than assuming the requested sensor orientation was applied.
        let fittingPanel = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = app.windows.firstMatch.frame
            let expectedHeight: CGFloat = frame.width > frame.height ? 96 : 216
            return abs(strip.frame.height - expectedHeight) < 1
        }, object: strip)
        XCTAssertEqual(XCTWaiter.wait(for: [fittingPanel], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["JournalExpandCandidates"].isHittable)
        XCTAssertTrue(app.buttons["Submit"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture("Candidates fit the current window after a rotation request")
        XCUIDevice.shared.orientation = .portrait
        let portraitPanel = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in strip.frame.height > 100 }, object: strip)
        XCTAssertEqual(XCTWaiter.wait(for: [portraitPanel], timeout: 5), .completed)
    }

    private func openFinalEditor(_ app: XCUIApplication) {
        let options = app.buttons["More journal options"].firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: options)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        options.tap()
        let edit = app.buttons["Edit final"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
    }

    private func openJournal(onboarding: Bool) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "mode-navigation", onboarding ? "-journal-keyboard-onboarding" : "-journal-keyboard-keep"]
        app.launch()
        XCTAssertTrue(app.buttons["app-mode-picker"].waitForExistence(timeout: 10))
        app.buttons["app-mode-picker"].tap()
        app.buttons["app-mode-journal"].tap()
        return app
    }

    private func openSettings(_ app: XCUIApplication) {
        app.buttons["app-account-menu"].tap()
        XCTAssertTrue(app.buttons["JournalKeyboard"].waitForExistence(timeout: 5))
        capture("Keyboard in the account menu Journal section")
        app.buttons["JournalKeyboard"].tap()
        XCTAssertTrue(app.buttons["JournalKeyboardConfirm"].waitForExistence(timeout: 5))
    }

    private func dismissKeyboard(_ app: XCUIApplication) {
        let accessory = app.buttons["JournalExpandCandidates"]
        if accessory.exists && accessory.label == "Hide keyboard" { accessory.tap() }
    }

    private func capture(_ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
