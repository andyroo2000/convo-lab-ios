import XCTest

final class ConvoLabUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testFixtureRendersProductionLoginView() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "login-screen"]
        app.launch()

        XCTAssertTrue(
            app.descendants(matching: .any)["ConvoLab Journal"].firstMatch.waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.textFields["Email"].exists)
        XCTAssertTrue(app.secureTextFields["Password"].exists)
        XCTAssertTrue(app.buttons["Sign in"].exists)
        XCTAssertFalse(app.buttons["Sign in"].isEnabled)
    }

    @MainActor
    func testRestoresLoginIntoProductionRootViewAcrossRelaunch() {
        let app = launchFixture("login-restoration", reset: true)
        XCTAssertTrue(app.buttons["app-mode-picker"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        let keyboardChoice = app.buttons["Close keyboard choice"]
        if keyboardChoice.waitForExistence(timeout: 3) { keyboardChoice.tap() }
        app.buttons["app-account-menu"].tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 3))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["SettingsClose-Settings"].waitForExistence(timeout: 5))

        app.terminate()
        launchFixture("login-restoration", reset: false, application: app)
        XCTAssertTrue(app.buttons["app-mode-picker"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testRatingConfirmationForUnchangedMasteryAndPromotion() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "offline-review", "-ui-test-review-navigation"]
        app.launchEnvironment["UI_TEST_RESET"] = "1"
        app.launch()
        let reveal = app.buttons["Reveal answer"]
        for rating in ["Good", "Easy"] {
            XCTAssertTrue(reveal.waitForExistence(timeout: 5))
            reveal.tap()
            let grade = app.buttons[rating]
            grade.tap()
            XCTAssertTrue(grade.isSelected)
            XCTAssertFalse(grade.isEnabled)
        }
        XCTAssertTrue(app.staticTexts["Nice work"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDemotionKeepsFailedRatingSelectedUntilNextCard() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "offline-review", "-ui-test-review-navigation"]
        app.launchEnvironment["UI_TEST_RESET"] = "1"
        app.launch()
        let reveal = app.buttons["Reveal answer"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 8))
        reveal.tap()
        let again = app.buttons["Again"]
        again.tap()
        XCTAssertTrue(again.isSelected)
        XCTAssertFalse(again.isEnabled)
        XCTAssertTrue(reveal.waitForExistence(timeout: 5))
        XCTAssertFalse(again.exists)
    }

    @MainActor
    func testOfflineReviewRemainsQueuedAcrossRelaunch() {
        let app = launchFixture("offline-review", reset: true)
        XCTAssertTrue(app.textViews["復習する"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["StudyEndSessionButton"].isHittable)
        app.buttons["Reveal answer"].tap()
        XCTAssertTrue(app.buttons["Good"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["StudyEndSessionButton"].isHittable)
        app.buttons["Good"].tap()
        XCTAssertTrue(app.staticTexts["Nice work"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["おつかれさまでした！"].exists)
        XCTAssertFalse(app.staticTexts["Newly stabilized"].exists)
        XCTAssertFalse(app.staticTexts["Toughest this session"].exists)
        let pendingCount = app.staticTexts["pending-offline-review-count"]
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate(
                        format: "label == %@",
                        "Pending offline reviews: 1"
                    ),
                    object: pendingCount
                )],
                timeout: 8
            ),
            .completed
        )

        XCUIDevice.shared.press(.home)
        let leftForeground = app.wait(for: .runningBackground, timeout: 3)
            || app.state == .runningBackgroundSuspended
        XCTAssertTrue(leftForeground)
        app.terminate()
        launchFixture("offline-review", reset: false, application: app)
        XCTAssertTrue(pendingCount.waitForExistence(timeout: 8))
        XCTAssertEqual(pendingCount.label, "Pending offline reviews: 1")
    }

    @MainActor
    func testCreateCardDraftRecoversAcrossRelaunch() {
        let app = launchFixture("create-card-recovery", reset: true)
        prepareFailingAudioRecognitionDraft(app)

        app.terminate()
        launchFixture("create-card-recovery", reset: false, application: app)
        let recovery = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Resume audio recognition draft")
        ).firstMatch
        XCTAssertTrue(recovery.waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Resume audio recognition draft")
        ).count, 1)
        recovery.tap()
        XCTAssertTrue(app.navigationBars["Resume Draft"].waitForExistence(timeout: 8))
        for _ in 0..<3 {
            app.swipeDown()
        }
        let recoveredAnswer = app.textFields
            .matching(NSPredicate(format: "value == %@", "忘れない"))
            .firstMatch
        XCTAssertTrue(recoveredAnswer.waitForExistence(timeout: 8))
        XCTAssertEqual(recoveredAnswer.value as? String, "忘れない")

        let recoveredMeaning = app.textFields["card-editor-answer-meaning"]
        XCTAssertTrue(recoveredMeaning.waitForExistence(timeout: 8))
        XCTAssertEqual(recoveredMeaning.value as? String, "not to forget")
        replaceText(
            in: recoveredMeaning,
            currentText: "not to forget",
            with: "always remember"
        )
        let retryPrepare = app.buttons["Prepare"]
        XCTAssertTrue(retryPrepare.isEnabled)
        retryPrepare.tap()
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["card-editor-error"].waitForExistence(timeout: 8))

        app.terminate()
        launchFixture("create-card-recovery", reset: false, application: app)
        let restagedRecovery = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Resume audio recognition draft")
        ).firstMatch
        XCTAssertTrue(restagedRecovery.waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Resume audio recognition draft")
        ).count, 1)
        restagedRecovery.tap()
        XCTAssertTrue(app.navigationBars["Resume Draft"].waitForExistence(timeout: 8))
        let restagedMeaning = app.textFields["card-editor-answer-meaning"]
        XCTAssertTrue(restagedMeaning.waitForExistence(timeout: 8))
        XCTAssertEqual(restagedMeaning.value as? String, "always remember")
    }

    @MainActor
    func testBracketedSentencePreviewsWithoutASeparateAnswerField() {
        let app = launchFixture("create-card-recovery", reset: true)
        openCardEditor(app, practice: "Fill in the blank")
        let sentence = app.textFields["card-editor-sentence"]
        XCTAssertTrue(sentence.waitForExistence(timeout: 5))
        sentence.tap()
        sentence.typeText("雨が")
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        sentence.typeText("[降る]。")
        XCTAssertTrue(app.buttons["Save"].isEnabled)
        XCTAssertFalse(app.textFields["Restored sentence"].exists)
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Front of card"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openCardEditor(_ app: XCUIApplication, practice: String) {
        let create = app.buttons["Create Card"]
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        create.tap()
        let cardType = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@", "card-editor-practice")
        ).firstMatch
        XCTAssertTrue(cardType.waitForExistence(timeout: 5))
        cardType.tap()
        let option = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", practice)
        ).firstMatch
        XCTAssertTrue(waitForHittable(option, timeout: 20))
        option.tap()
    }

    @MainActor
    private func prepareFailingAudioRecognitionDraft(_ app: XCUIApplication) {
        openCardEditor(app, practice: "Listen")
        let answer = app.textFields["Japanese answer"]
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        answer.tap()
        answer.typeText("忘れない")
        let meaning = app.textFields["Meaning (optional)"]
        meaning.tap()
        meaning.typeText("not to forget")
        let prepare = app.buttons["Prepare"]
        XCTAssertTrue(prepare.isEnabled)
        prepare.tap()
        app.swipeUp()
        XCTAssertTrue(
            app.staticTexts["card-editor-error"]
                .waitForExistence(timeout: 8)
        )

    }

    @MainActor
    func testDailyAudioPlaybackUsesProductionControls() {
        let app = launchFixture("daily-audio-playback", reset: true)
        XCTAssertTrue(
            app.buttons["Show text"].waitForExistence(timeout: 8)
        )
        app.buttons["Show text"].tap()
        XCTAssertTrue(app.staticTexts["Today I will practice Japanese."].exists)
        app.buttons["Hide text"].tap()
        let play = app.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        play.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 3))
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testGoogleCalendarConnectsThroughProductionSettingsFlow() {
        let app = launchFixture("calendar-connection", reset: true)
        app.buttons["SettingsChapter-Connections"].tap()
        app.buttons["Google Calendar"].tap()
        let connect = app.buttons["Connect Google Calendar"]
        for _ in 0..<5 where !connect.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(connect.waitForExistence(timeout: 8))
        XCTAssertTrue(connect.isHittable)
        connect.tap()
        XCTAssertTrue(app.staticTexts["Connected"].waitForExistence(timeout: 8))
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(NSPredicate(
                    format: "label CONTAINS %@",
                    "calendar@ui-tests.invalid"
                ))
                .firstMatch.exists
        )
        let calendarSettings = app.buttons["Calendar Settings"]
        for _ in 0..<3 where !calendarSettings.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(calendarSettings.waitForExistence(timeout: 8))
        XCTAssertTrue(calendarSettings.isHittable)
    }

    @MainActor
    func testSatoriReaderSetupIsDiscoverableOnlyThroughSettings() {
        let app = launchFixture("calendar-connection", reset: true)
        app.buttons["SettingsChapter-Connections"].tap()
        let integration = app.buttons["SatoriReaderIntegrationLink"]
        for _ in 0..<5 where !integration.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(integration.waitForExistence(timeout: 8))
        XCTAssertTrue(integration.isHittable)
        integration.tap()

        XCTAssertTrue(app.navigationBars["Satori Reader"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Tracking not detected"].exists)
        XCTAssertTrue(app.staticTexts["1. Track opening Satori Reader"].exists)
        let startTest = app.buttons["Start Test"]
        for _ in 0..<3 where !startTest.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(startTest.waitForExistence(timeout: 8))
        XCTAssertTrue(startTest.isHittable)
        let openShortcuts = app.buttons["Open Shortcuts"]
        for _ in 0..<2 where !openShortcuts.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(openShortcuts.waitForExistence(timeout: 8))
        XCTAssertTrue(openShortcuts.isHittable)
    }

    @MainActor
    func testEndingReviewPreservesCompletedWorkAndClearsModeAction() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "offline-review", "-ui-test-review-navigation"]
        app.launchEnvironment["UI_TEST_RESET"] = "1"
        app.launch()
        let end = app.buttons["StudyEndSessionButton"]
        XCTAssertTrue(end.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["app-mode-picker"].exists)
        app.buttons["Reveal answer"].tap()
        app.buttons["Good"].tap()
        XCTAssertTrue(app.staticTexts["Pending offline reviews: 1"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Reveal answer"].waitForExistence(timeout: 8))
        end.tap()
        XCTAssertTrue(app.buttons["Review cards"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Pending offline reviews: 1"].exists)
        XCTAssertTrue(app.staticTexts["Timer stopped"].exists)
        XCTAssertTrue(app.staticTexts["Time record saved"].exists)
        XCTAssertFalse(end.exists)
        XCTAssertTrue(app.buttons["app-mode-picker"].waitForExistence(timeout: 5))
        app.buttons["app-mode-picker"].tap()
        app.buttons["Readings"].tap()
        XCTAssertTrue(app.staticTexts["Readings landing"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testReviewHeaderFitsAccessibilityTextSize() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "offline-review",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment["UI_TEST_RESET"] = "1"
        app.launch()
        let end = app.buttons["StudyEndSessionButton"]
        let picker = app.buttons["app-mode-picker"]
        XCTAssertTrue(end.waitForExistence(timeout: 8))
        XCTAssertTrue(end.isHittable)
        XCTAssertFalse(picker.exists)
        end.tap()
        XCTAssertTrue(app.buttons["Review cards"].waitForExistence(timeout: 5))
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
    }

    @MainActor
    func testReviewCanEndAndReturnToStudy() {
        let app = launchFixture("study-dashboard", reset: true)
        let reviews = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reviews,")).firstMatch
        XCTAssertTrue(reviews.waitForExistence(timeout: 8))
        reviews.tap()
        let end = app.buttons["StudyEndSessionButton"]
        XCTAssertTrue(end.waitForExistence(timeout: 8))
        XCTAssertTrue(end.isHittable)
        XCTAssertFalse(app.buttons["app-mode-picker"].exists)
        end.tap()
        XCTAssertTrue(reviews.waitForExistence(timeout: 5))
        XCTAssertFalse(end.exists)
    }

    @MainActor
    func testViewQueueOpensQueueWithoutStartingLesson() {
        let app = launchFixture("study-dashboard", reset: true)
        let queue = app.buttons["View queue"]
        XCTAssertTrue(queue.waitForExistence(timeout: 8))
        queue.tap()
        let selected = app.segmentedControls.buttons["Queue"]
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        XCTAssertTrue(selected.isSelected)
    }

    @MainActor
    func testStudyDashboardUsesCompactSourceDrivenPresentation() {
        let app = launchFixture("study-dashboard", reset: true)
        XCTAssertTrue(app.staticTexts["Review"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Learn"].exists)
        XCTAssertTrue(app.staticTexts["Daily Audio"].exists)
        XCTAssertTrue(app.buttons["Show text"].exists)
        XCTAssertFalse(app.staticTexts["Item Spread"].exists)
        attachScreen(app, named: "Study home")
        app.buttons["New audio drill"].tap()
        XCTAssertTrue(app.staticTexts["Drill length"].waitForExistence(timeout: 5))
        attachScreen(app, named: "New audio drill")
        app.buttons["45 min"].tap()
        app.buttons["Generate 45-min drill"].tap()
        XCTAssertTrue(app.staticTexts["Replace today’s recording?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Replace recording"].exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Show text"].exists)
    }

    @MainActor
    private func attachScreen(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func waitForHittable(
        _ element: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        XCTWaiter.wait(
            for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == 1 AND hittable == 1"),
                object: element
            )],
            timeout: timeout
        ) == .completed
    }

    @MainActor
    private func replaceText(
        in element: XCUIElement,
        currentText: String,
        with replacement: String
    ) {
        element.coordinate(
            withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)
        ).tap()
        element.typeText(
            String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentText.count)
        )
        element.typeText(replacement)
        XCTAssertEqual(element.value as? String, replacement)
    }

    @MainActor
    @discardableResult
    private func launchFixture(
        _ fixture: String,
        reset: Bool,
        application: XCUIApplication = XCUIApplication()
    ) -> XCUIApplication {
        application.launchArguments = ["-ui-test-fixture", fixture]
        application.launchEnvironment["UI_TEST_RESET"] = reset ? "1" : "0"
        application.launch()
        return application
    }
}
