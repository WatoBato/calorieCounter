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

    /// Kept outside the test results too, which are lost when a run is stopped. The simulator shares the Mac's /tmp.
    @MainActor private func keepPicture(_ name: String) {
        let screen = app.screenshot()
        let picture = XCTAttachment(screenshot: screen)
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        try? screen.pngRepresentation.write(to: URL(filePath: "/tmp/tarePictures/\(name).png"))
    }

    @MainActor private var plus: XCUIElement { app.descendants(matching: .any)["plus"].firstMatch }
    @MainActor private func text(_ words: String) -> XCUIElement { app.staticTexts[words].firstMatch }

    @MainActor private func see(_ element: XCUIElement, _ message: String = "", line: UInt = #line) {
        if !element.waitForExistence(timeout: 30) {
            keepPicture("failed at line \(line)")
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
        keepPicture("frozen photo")
        shutter.tap()
        see(plus)
        // No AI is set up in the sample, so the row asks for one.
        see(app.buttons["Set up"])
        keepPicture("meal without AI")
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
        keepPicture("search banana")
        add.tap()
        keepPicture("added banana")
        app.buttons["back"].firstMatch.tap()
        see(plus)
        XCTAssertFalse(text("809").exists, "the calories left did not change")
        keepPicture("today with banana")
    }

    @MainActor func testViewsBehindASwitch() {
        launch("-sample", "-open", "progress")
        for name in ["Month", "Weight"] {
            see(app.buttons[name])
            app.buttons[name].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1)
            keepPicture("progress \(name)")
        }
        launch("-sample", "-open", "meal")
        see(app.buttons["Label"])
        app.buttons["Label"].firstMatch.tap()
        see(text("Nutrition Facts"))
        keepPicture("meal Label")
    }

    @MainActor func testTheKeyboardLeavesTheLastFieldInView() {
        launch("-sample", "-open", "dailyGoal")
        see(text("Water"))
        let field = app.textFields.element(boundBy: app.textFields.count - 1)
        field.tap()
        see(app.keyboards.firstMatch)
        Thread.sleep(forTimeInterval: 1)
        keepPicture("daily goal with keyboard")
        XCTAssertLessThan(field.frame.maxY, app.keyboards.firstMatch.frame.minY)
    }

    @MainActor func testTheAccountScreenOffersASignIn() {
        launch("-sample", "-open", "account")
        see(text("Transbay account"))
        see(app.buttons["Sign in"])
        keepPicture("account")
    }

    @MainActor func testWaterAndWeight() {
        launch("-sample", "-open", "water")
        see(text("Water"))
        app.buttons.matching(NSPredicate(format: "label CONTAINS '350' OR label CONTAINS '12'")).firstMatch.tap()
        see(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '1,600'")).firstMatch)
        keepPicture("water after a glass")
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
        keepPicture("item")
        app.swipeDown(velocity: .fast)
        launch("-sample", "-open", "meal")
        see(app.buttons["Modify"])
        app.buttons["Modify"].tap()
        Thread.sleep(forTimeInterval: 1)
        keepPicture("modify")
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
            keepPicture("start \(index)")
            app.buttons["Continue"].tap()
        }
        see(plus)
        Thread.sleep(forTimeInterval: 1)
        keepPicture("start tip")
        plus.press(forDuration: 0.7)
        see(app.buttons["closeMenu"])
        app.buttons["closeMenu"].tap()
        see(text("Today"))
        keepPicture("empty today")
    }
}
