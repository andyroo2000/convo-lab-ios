import UIKit
import XCTest

final class StudySessionEditingUITests: XCTestCase {
    @MainActor
    func testMenuEditAndPencilCancelKeepTheRevealedCardUntilGrading() {
        let app = launch()
        let reveal = app.buttons["Reveal answer"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 8))
        reveal.tap()
        let pencil = app.buttons["StudyAnswerEditButton"]
        XCTAssertTrue(pencil.waitForExistence(timeout: 5))
        XCTAssertTrue(pencil.isHittable)
        app.buttons["StudyAnswerCardActionsButton"].tap()
        let edit = app.buttons["Edit card"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 4))
        edit.tap()
        let meaning = app.textFields["card-editor-answer-meaning"]
        XCTAssertTrue(meaning.waitForExistence(timeout: 5))
        meaning.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        meaning.typeText(" again")
        XCTAssertTrue(app.buttons["Save"].isEnabled)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["to review again"].waitForExistence(timeout: 5))
        let pending = app.staticTexts["pending-offline-review-count"]
        XCTAssertEqual(pending.label, "Pending offline reviews: 0")

        pencil.tap()
        XCTAssertTrue(meaning.waitForExistence(timeout: 5))
        XCTAssertEqual(meaning.value as? String, "to review again")
        app.buttons["Cancel"].tap()
        let good = app.buttons["Good"]
        XCTAssertTrue(good.waitForExistence(timeout: 5))
        XCTAssertFalse(reveal.exists)
        XCTAssertEqual(pending.label, "Pending offline reviews: 0")
        good.tap()
        XCTAssertTrue(pending.wait(for: \.label, toEqual: "Pending offline reviews: 1", timeout: 5))
    }

    @MainActor
    func testFirstLookEditReturnsToTheSameLessonCard() {
        let app = launch(["-ui-test-lesson-audio"])
        let next = app.buttons["Next"]
        XCTAssertTrue(next.waitForExistence(timeout: 8))
        next.tap()
        let position = app.staticTexts["Card 2 of 4"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        app.buttons["StudyAnswerEditButton"].tap()
        XCTAssertTrue(app.navigationBars["Edit Card"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Delete Card"].exists)
        XCTAssertFalse(app.buttons["View or edit learning path"].exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        XCTAssertTrue(next.isHittable)
    }

    @MainActor
    func testLoadingLessonBackgroundReachesBothSidesOfTheScreen() throws {
        let app = launch(["-ui-test-lesson-audio", "-ui-test-hold-lesson-loading"])
        XCTAssertTrue(app.descendants(matching: .any)["Loading lesson…"].waitForExistence(timeout: 8))
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let center = try paperColor(image, fraction: 0.5)
        for x in [0.04, 0.96] {
            let edge = try paperColor(image, fraction: x)
            for channel in 0..<3 {
                XCTAssertEqual(Double(edge[channel]), Double(center[channel]), accuracy: 9)
            }
        }
    }

    private func paperColor(_ image: CGImage, fraction: CGFloat) throws -> [UInt8] {
        let rect = CGRect(x: CGFloat(image.width) * fraction, y: CGFloat(image.height) * 0.35,
                          width: 20, height: 20)
        let sample = try XCTUnwrap(image.cropping(to: rect))
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                              bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try XCTUnwrap(context.data)
        return Array(UnsafeRawBufferPointer(start: data, count: 3))
    }

    @MainActor
    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-fixture", "offline-review"] + arguments
        app.launchEnvironment["UI_TEST_RESET"] = "1"
        app.launch()
        return app
    }
}
