import XCTest

final class ModeNavigationUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testRootActionsStayInModeRowAndManagementHasNoMoreParent() {
        let app = launchShell()
        selectMode("study", app: app)
        let sync = app.buttons["StudySyncButton"]
        assertInModeRow(sync, app: app)
        attachModeMenu(app, currentMode: "study")
        let initialY = sync.frame.midY
        app.swipeUp()
        XCTAssertEqual(sync.frame.midY, initialY, accuracy: 2)
        XCTAssertTrue(sync.isHittable)
        selectMode("cards", app: app)
        assertInModeRow(app.buttons["CardsCreateButton"], app: app)
        assertInModeRow(app.buttons["CardsMoreButton"], app: app)
        XCTAssertFalse(app.navigationBars["Cards"].exists)
        attachScreenshot(app, name: "Cards compact header in dark device appearance")
        for mode in ["time", "settings"] {
            if mode == "settings" {
                app.buttons["app-account-menu"].tap()
                app.buttons["Settings"].tap()
                XCTAssertTrue(app.buttons["SettingsClose-Settings"].waitForExistence(timeout: 5))
            } else {
                selectMode(mode, app: app)
            }
            XCTAssertFalse(app.navigationBars["More"].exists)
            XCTAssertFalse(app.buttons["More"].exists)
            XCTAssertFalse(app.navigationBars.buttons["Back"].exists)
            XCTAssertFalse(app.tabBars.firstMatch.exists)
            attachScreenshot(app, name: "\(mode) root without More navigation")
        }
        assertSettingsDetailBack(app)
        app.buttons["SettingsClose-Settings"].tap()
        selectMode("study", app: app)
        assertInModeRow(sync, app: app)
    }

    @MainActor
    func testCardsQueueEditingSelectionAndSearchRemainAvailable() {
        let app = launchShell()
        selectMode("cards", app: app)
        let firstCard = app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@", "First queued card"
        )).firstMatch
        XCTAssertTrue(firstCard.waitForExistence(timeout: 8))
        toggleQueueEditing(app, expectedLabel: "Edit queue")
        let reorder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder")).firstMatch
        XCTAssertTrue(reorder.waitForExistence(timeout: 3))
        XCTAssertTrue(reorder.isHittable)
        app.segmentedControls.buttons["All Cards"].tap()
        XCTAssertFalse(app.buttons["CardsMoreButton"].exists)
        app.segmentedControls.buttons["Queue"].tap()
        XCTAssertFalse(reorder.exists)
        toggleQueueEditing(app, expectedLabel: "Edit queue")
        selectMode("study", app: app)
        selectMode("cards", app: app)
        XCTAssertFalse(reorder.exists)
        toggleQueueEditing(app, expectedLabel: "Edit queue")
        toggleQueueEditing(app, expectedLabel: "Done editing")
        app.buttons["CardsMoreButton"].tap()
        let studySelection = app.buttons["Study Lesson Cards Now"]
        XCTAssertTrue(studySelection.waitForExistence(timeout: 5))
        studySelection.tap()
        let next = app.buttons["CardsNextSelectionButton"]
        assertInModeRow(next, app: app)
        XCTAssertFalse(next.isEnabled)
        firstCard.tap()
        XCTAssertTrue(next.isEnabled)
        next.tap()
        let setup = app.alerts["Study lesson cards now"]
        XCTAssertTrue(setup.waitForExistence(timeout: 3))
        setup.buttons["Cancel"].tap()
        app.buttons["CardsCancelSelectionButton"].tap()
        assertInModeRow(app.buttons["CardsCreateButton"], app: app)
        app.segmentedControls.buttons["All Cards"].tap()
        let search = app.textFields["CardsSearchField"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertTrue(search.isHittable)
        search.tap()
        search.typeText("forest")
        XCTAssertEqual(search.value as? String, "forest")
    }

    @MainActor
    func testReadingKeepsItsPageAndHierarchyAcrossModeSwitches() {
        let app = launchShell()
        selectMode("readings", app: app)
        let book = app.buttons["reading-library-navigation-book"]
        XCTAssertTrue(book.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["reading-back"].exists)
        attachScreenshot(app, name: "Readings light mode header in dark device appearance")
        attachModeMenu(app, currentMode: "readings")
        book.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "小さな犬")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Theme: Ink & cobalt"].waitForExistence(timeout: 8))
        app.buttons["Page 24, choose page"].tap()
        app.buttons["Page 25"].tap()
        XCTAssertTrue(app.buttons["Page 25, choose page"].waitForExistence(timeout: 5))
        selectMode("study", app: app)
        assertInModeRow(app.buttons["StudySyncButton"], app: app)
        selectMode("readings", app: app)
        XCTAssertTrue(app.buttons["Page 25, choose page"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["reading-back"].isHittable)
        attachScreenshot(app, name: "Reader retained after switching modes")
        app.buttons["reading-back"].tap()
        XCTAssertTrue(app.buttons["reading-book-back"].waitForExistence(timeout: 5))
        app.buttons["reading-book-back"].tap()
        XCTAssertTrue(book.waitForExistence(timeout: 5))
    }

    @MainActor
    func testJournalHasItsOwnMenuPosition() {
        let app = launchShell()
        XCTAssertFalse(app.buttons["StudyJournalLink"].exists)
        app.buttons["app-mode-picker"].tap()
        let journal = app.buttons["app-mode-journal"]
        XCTAssertTrue(journal.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["app-mode-dailyAudio"].exists)
        XCTAssertGreaterThan(journal.frame.minY, app.buttons["app-mode-study"].frame.maxY)
        XCTAssertLessThan(journal.frame.maxY, app.buttons["app-mode-readings"].frame.minY)
        journal.tap()
        XCTAssertTrue(app.textViews["Journal entry"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars.buttons["Study"].exists)
    }

    @MainActor
    func testJournalKeepsDraftAndBackNavigationAcrossModeSwitches() {
        let app = launchShell()
        XCTAssertFalse(app.buttons["StudyJournalLink"].exists)
        selectMode("journal", app: app)
        let body = app.textViews["Journal entry"]
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        body.tap()
        body.typeText("A journal draft kept on this device.")
        selectMode("cards", app: app)
        selectMode("journal", app: app)
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertEqual(body.value as? String, "A journal draft kept on this device.")
        attachScreenshot(app, name: "Journal draft retained across modes")
        app.buttons["Contents"].tap()
        XCTAssertTrue(app.buttons["JournalNewEntry"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Untitled entry"].firstMatch.exists)
    }

    @MainActor
    func testJournalShowsCompactCorrectionAndVoicePicker() {
        let app = launchShell()
        app.buttons["app-mode-picker"].tap()
        app.buttons["app-mode-journal"].tap()
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 5))
        app.buttons["Contents"].tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "A movie night")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        XCTAssertTrue(app.buttons["Final"].waitForExistence(timeout: 5))
        app.buttons["Draft"].tap()
        XCTAssertTrue(app.buttons["Draft"].isSelected)
        XCTAssertTrue(app.buttons["More journal options"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Edit entry"].exists)
        app.buttons["Final"].tap()
        XCTAssertTrue(app.buttons["More journal options"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Edit corrected version"].exists)
        XCTAssertTrue(app.buttons["Listen corrected version"].exists)
        app.buttons["More journal options"].firstMatch.tap()
        XCTAssertTrue(app.buttons["JournalVoicePicker"].waitForExistence(timeout: 5))
        app.buttons["Copy text"].tap()
        app.buttons["Draft"].tap()
        let highlighted = app.descendants(matching: .any)["JournalHighlightedEntry"].firstMatch
        XCTAssertTrue(highlighted.exists)
        highlighted.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        let explanation = app.textViews.matching(NSPredicate(format: "label CONTAINS %@", "is the polite past form.")).firstMatch
        XCTAssertTrue(explanation.waitForExistence(timeout: 5))
        attachScreenshot(app, name: "Journal correction popover with Japanese and English")
    }

    @MainActor
    func testJournalAnswerBecomesAnIndependentUnlistedEntry() {
        let app = launchShell(arguments: ["-journal-saved-answer-fixture"])
        app.buttons["app-mode-picker"].tap()
        app.buttons["app-mode-journal"].tap()
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 5))
        app.buttons["Contents"].tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "A movie night")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        let hana = app.buttons["Hana"]
        for _ in 0..<3 where !hana.isHittable { app.swipeUp() }
        XCTAssertTrue(hana.waitForExistence(timeout: 5))
        hana.tap()
        XCTAssertTrue(app.buttons["Show English"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Who did you watch it with?"].exists)
        app.swipeUp()
        app.buttons["Show English"].tap()
        attachScreenshot(app, name: "Compact tutor English popover")
        XCTAssertTrue(app.staticTexts["Who did you watch it with?"].waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.6)).tap()
        let answer = app.textViews["Your answer"]
        answer.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        answer.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Saved unfinished reply".count))
        answer.typeText("With a friend.")
        app.buttons["Done"].tap()
        app.buttons["Submit"].tap()
        let reply = app.otherElements["Your reply"].firstMatch
        for _ in 0..<4 where !reply.isHittable { app.swipeUp() }
        XCTAssertTrue(reply.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Your reply"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Draft").count, 2)
        XCTAssertEqual(app.buttons.matching(identifier: "Final").count, 2)
        XCTAssertFalse(app.buttons["Undo last addition"].exists)
        XCTAssertFalse(app.staticTexts["Your tutor could not be loaded or saved. Please try again."].exists)
        XCTAssertFalse(app.staticTexts["Where did you watch it?"].exists)
        attachScreenshot(app, name: "Independent journal answer with its own Draft Final pill")

    }

    @MainActor
    private func launchShell(arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-test-fixture", "mode-navigation", "-AppleInterfaceStyle", "Dark",
            "-reading-theme", "system", "-reading-format", "Phone reader",
        ]
        app.launchArguments += arguments
        app.launch()
        XCTAssertTrue(app.buttons["app-mode-picker"].waitForExistence(timeout: 8))
        return app
    }

    @MainActor
    private func selectMode(_ mode: String, app: XCUIApplication) {
        app.buttons["app-mode-picker"].tap()
        let destination = app.buttons["app-mode-\(mode)"]
        XCTAssertTrue(destination.waitForExistence(timeout: 3))
        destination.tap()
        XCTAssertTrue(app.buttons["app-mode-picker"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func assertInModeRow(_ action: XCUIElement, app: XCUIApplication) {
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertTrue(action.isHittable)
        let picker = app.buttons["app-mode-picker"]
        XCTAssertEqual(action.frame.midY, picker.frame.midY, accuracy: 3)
        XCTAssertGreaterThanOrEqual(action.frame.minX, picker.frame.maxX)
    }

    @MainActor
    private func toggleQueueEditing(_ app: XCUIApplication, expectedLabel: String) {
        app.buttons["CardsMoreButton"].tap()
        let edit = app.buttons["CardsEditQueueButton"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        XCTAssertEqual(edit.label, expectedLabel)
        edit.tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 5))
        let reorder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder")).firstMatch
        if expectedLabel == "Edit queue" {
            XCTAssertTrue(reorder.waitForExistence(timeout: 5))
        } else {
            XCTAssertTrue(reorder.waitForNonExistence(timeout: 5))
        }
    }

    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func attachModeMenu(_ app: XCUIApplication, currentMode: String) {
        app.buttons["app-mode-picker"].tap()
        let destination = app.buttons["app-mode-\(currentMode)"]
        XCTAssertTrue(destination.waitForExistence(timeout: 3))
        attachScreenshot(app, name: "\(currentMode) destination menu in dark device appearance")
        destination.tap()
    }

    @MainActor
    private func assertSettingsDetailBack(_ app: XCUIApplication) {
        app.buttons["SettingsChapter-Connections"].tap()
        let integration = app.buttons["SatoriReaderIntegrationLink"]
        for _ in 0..<4 where !isFullyVisibleSettingsRow(integration, app: app) {
            app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(isFullyVisibleSettingsRow(integration, app: app))
        integration.tap()
        let detail = app.navigationBars["Satori Reader"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        let back = detail.buttons.firstMatch
        XCTAssertTrue(back.isHittable)
        back.tap()
        XCTAssertTrue(integration.waitForExistence(timeout: 5))
        XCTAssertFalse(detail.exists)
        XCTAssertFalse(app.navigationBars.buttons["Back"].exists)
    }

    @MainActor
    private func isFullyVisibleSettingsRow(_ row: XCUIElement, app: XCUIApplication) -> Bool {
        guard row.exists, row.isHittable else { return false }
        // XCTest can consider a few pixels behind the home indicator hittable.
        return row.frame.minY > app.buttons["app-mode-picker"].frame.maxY
            && row.frame.maxY < app.frame.maxY - 60
    }
}
