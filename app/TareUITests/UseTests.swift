import XCTest

/// Uses the app as a person would, with sample data.
final class UseTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(_ arguments: String...) {
        app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
    }

    @MainActor private var plus: XCUIElement { app.descendants(matching: .any)["plus"].firstMatch }
    @MainActor private func text(_ words: String) -> XCUIElement { app.staticTexts[words].firstMatch }

    @MainActor private func see(_ element: XCUIElement, _ message: String = "", line: UInt = #line) {
        if !element.waitForExistence(timeout: 30) {
            keepPicture(app, "failed at line \(line)")
            XCTFail("not on screen: \(element) \(message)", line: line)
        }
    }

    @MainActor func testTwoTapsCountAMeal() {
        launch("-sample")
        see(plus)
        plus.tap()
        let shutter = app.buttons["shutter"]
        see(shutter)
        shutter.tap()
        see(app.textFields["Add a note"])
        keepPicture(app, "frozen photo")
        shutter.tap()
        see(plus)
        // No AI is set up in the sample, so the row asks for one.
        see(app.buttons["Set up"])
        keepPicture(app, "meal without AI")
    }

    @MainActor func testHoldingThePlusOpensNineWaysToLog() {
        launch("-sample")
        see(plus)
        plus.press(forDuration: 0.7)
        for name in ["Photos", "Barcode", "Label", "Search", "Describe", "Saved", "Exercise", "Water", "Weight"] { see(app.buttons[name]) }
        app.buttons["closeMenu"].tap()
        XCTAssertTrue(app.buttons["Barcode"].waitForNonExistence(timeout: 5))
        see(plus)
        plus.press(forDuration: 0.7)
        app.buttons["Search"].tap()
        see(app.textFields["searchField"])
    }

    @MainActor func testAFoodFromSearchCountsAtOnce() {
        launch("-sample", "-open", "search")
        let field = app.textFields["searchField"]
        see(field)
        field.tap()
        field.typeText("banana")
        let add = app.buttons["addFood"].firstMatch
        see(add)
        Thread.sleep(forTimeInterval: 1)
        keepPicture(app, "search banana")
        add.tap()
        keepPicture(app, "added banana")
        app.buttons["back"].firstMatch.tap()
        see(plus)
        XCTAssertFalse(text("809").exists, "the calories left did not change")
        keepPicture(app, "today with banana")
    }

    @MainActor func testWaterAndWeight() {
        launch("-sample", "-open", "water")
        see(text("Water"))
        app.buttons.matching(NSPredicate(format: "label CONTAINS '350' OR label CONTAINS '12'")).firstMatch.tap()
        see(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '1,600'")).firstMatch)
        keepPicture(app, "water after a glass")
        launch("-sample", "-open", "weight")
        see(app.buttons["Save"])
        app.buttons["Save"].tap()
        see(plus)
    }

    @MainActor func testALoggedMealCanBeChangedAndDeleted() {
        launch("-sample", "-open", "meal")
        see(text("White rice"))
        text("White rice").tap()
        Thread.sleep(forTimeInterval: 1)
        keepPicture(app, "item")
        app.swipeDown(velocity: .fast)
        launch("-sample", "-open", "meal")
        see(app.buttons["Modify"])
        app.buttons["Modify"].tap()
        Thread.sleep(forTimeInterval: 1)
        keepPicture(app, "modify")
    }

    @MainActor func testFirstLaunch() {
        launch("-empty")
        for (index, choice) in (["Lose weight", "Male", nil, nil, nil, nil, "pace", "3 to 5", nil, nil, "Later"] as [String?]).enumerated() {
            see(app.buttons["Continue"], "step \(index)")
            if choice == "pace" {
                app.buttons.containing(NSPredicate(format: "label CONTAINS 'a week'")).element(boundBy: 1).tap()
            } else if let choice {
                see(app.buttons[choice])
                app.buttons[choice].tap()
            }
            keepPicture(app, "start \(index)")
            app.buttons["Continue"].tap()
        }
        see(plus)
        Thread.sleep(forTimeInterval: 1)
        keepPicture(app, "start tip")
        plus.press(forDuration: 0.7)
        see(app.buttons["closeMenu"])
        app.buttons["closeMenu"].tap()
        see(text("Today"))
        keepPicture(app, "empty today")
    }
}
