import XCTest

/// Taps through the app the way a person would, with made-up workouts, and keeps a picture of each screen.
@MainActor
final class WorkoutFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-test-data"]
        app.launch()
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot(), quality: .medium)
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    func testLogAWorkout() {
        picture("1-home")
        app.buttons["Start new workout"].tap()
        app.buttons["Add exercise"].tap()
        XCTAssertTrue(app.buttons["add-Bench Press"].waitForExistence(timeout: 5))
        picture("2-add-exercise")
        app.buttons["add-Bench Press"].tap()

        // Last time's sets are already there. Typing replaces the number that was tapped.
        let weight = app.textFields["Bench Press, set 1, weight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        XCTAssertEqual(weight.value as? String, "185")
        weight.tap()
        sleep(1)
        weight.typeText("190")
        XCTAssertEqual(weight.value as? String, "190")
        app.buttons["Next"].tap()
        sleep(1)
        app.textFields["Bench Press, set 1, reps"].typeText("7")
        picture("3-typing")
        app.buttons["Done"].tap()

        app.buttons["Add set, Bench Press"].tap()
        XCTAssertTrue(app.textFields["Bench Press, set 4, reps"].waitForExistence(timeout: 5))
        app.buttons["Bench Press, delete set 2"].tap()
        app.buttons["Delete set"].tap()
        XCTAssertTrue(app.textFields["Bench Press, set 4, reps"].waitForNonExistence(timeout: 5))
        picture("4-workout")

        app.buttons["Bench Press history"].tap()
        XCTAssertTrue(app.staticTexts["185 × 8, 8, 6"].waitForExistence(timeout: 5))
        picture("5-history")
        app.navigationBars["Bench Press"].buttons["Done"].tap()

        app.swipeUp()
        app.buttons["End workout"].tap()
        XCTAssertTrue(app.buttons["End and save"].waitForExistence(timeout: 5))
        picture("6-end")
        app.buttons["End and save"].tap()
        XCTAssertTrue(app.buttons["Start new workout"].waitForExistence(timeout: 5))
        let saved = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "190 × 7")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        picture("7-home-after")

        // Deleting a past workout.
        saved.tap()
        app.swipeUp()
        app.buttons["Delete workout"].tap()
        XCTAssertTrue(app.staticTexts["This can't be undone."].waitForExistence(timeout: 5))
        picture("8-delete")
        // The button on the screen behind has the same name, but can't be tapped while the question is showing.
        app.buttons.matching(identifier: "Delete workout").allElementsBoundByIndex.first { $0.isHittable }?.tap()
        XCTAssertTrue(app.buttons["Start new workout"].waitForExistence(timeout: 5))
        XCTAssertTrue(saved.waitForNonExistence(timeout: 5))
    }

    func testOtherScreens() {
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["Past workouts"].waitForExistence(timeout: 5))
        picture("9-past-workouts")
        app.tabBars.buttons["Exercises"].tap()
        XCTAssertTrue(app.staticTexts["Your exercises"].waitForExistence(timeout: 5))
        picture("10-exercises")
        app.staticTexts["Bench Press"].tap()
        XCTAssertTrue(app.staticTexts["185 × 8, 8, 6"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Settings"].tap()
        app.buttons["Dark"].tap()
        app.buttons["Kilograms (kg)"].tap()
        picture("11-settings-dark")
        app.tabBars.buttons["Workout"].tap()
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "83.91 × 8, 8, 6")).firstMatch.waitForExistence(timeout: 5))
        picture("12-home-dark-kg")
    }
}
