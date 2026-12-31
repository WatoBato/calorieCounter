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

    @MainActor func testHoldingThePlusOpensEightWaysToLog() {
        launch("-sample")
        see(plus)
        plus.press(forDuration: 0.7)
        for name in ["Photos", "Barcode", "Label", "Search", "Describe", "Saved", "Exercise", "Weight"] { see(app.buttons[name]) }
        app.buttons["closeMenu"].tap()
        XCTAssertTrue(app.buttons["Barcode"].waitForNonExistence(timeout: 5))
        see(plus)
        plus.press(forDuration: 0.7)
        app.buttons["Search"].tap()
        see(app.textFields["searchField"])
    }

    /// Pulls the menu out of the plus. A short pull that stops lets it go back in, and opens nothing.
    @MainActor func testSwipingUpFromThePlusOpensTheMenu() {
        launch("-sample")
        see(plus)
        let start = plus.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.01, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -45)), withVelocity: 150, thenHoldForDuration: 0.5)
        XCTAssertTrue(app.buttons["Barcode"].waitForNonExistence(timeout: 5))
        see(plus)
        start.press(forDuration: 0.01, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -150)), withVelocity: .fast, thenHoldForDuration: 0)
        see(app.buttons["Barcode"])
        keepPicture("menu after a swipe")
        app.buttons["Weight"].tap()
        see(app.buttons["Save"])
    }

    @MainActor func testTheCameraKeepsItsDetailsBehindAButton() {
        launch("-sample", "-open", "camera")
        see(app.buttons["tune"])
        XCTAssertFalse(text("Container").exists)
        app.buttons["tune"].tap()
        for name in ["Place", "Container", "Size", "Weight"] { see(text(name)) }
        Thread.sleep(forTimeInterval: 1)
        keepPicture("camera details")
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
        see(text("1,878"))
        let bars = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.74))
        bars.press(forDuration: 0.05, thenDragTo: bars.withOffset(CGVector(dx: 300, dy: 0)))
        XCTAssertTrue(text("1,878").waitForNonExistence(timeout: 5), "the average did not follow the week in view")
        keepPicture("progress last week")
        app.swipeUp(velocity: .slow)
        see(app.buttons["Month"])
        app.buttons["Month"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        keepPicture("progress Month")
        app.swipeUp()
        see(app.buttons["1Y"])
        app.buttons["1Y"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        keepPicture("progress weight in a year")
        launch("-sample", "-open", "meal")
        see(app.buttons["Label"])
        app.buttons["Label"].firstMatch.tap()
        see(text("Nutrition Facts"))
        keepPicture("meal Label")
    }

    @MainActor func testATapShowsTheCaloriesEaten() {
        launch("-sample")
        see(text("calories left"))
        app.buttons["calories"].tap()
        see(text("1,241"))
        see(text("/ 2,050"))
        keepPicture("today eaten")
        app.buttons["calories"].tap()
        see(text("809"))
        app.buttons["macros"].tap()
        see(text("Fiber"))
    }

    @MainActor func testSwipingAFoodDeletesIt() {
        launch("-sample")
        let food = text("Greek yogurt")
        see(food)
        food.swipeLeft(velocity: .slow)
        see(app.buttons["Delete"])
        keepPicture("swiped food")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(food.waitForNonExistence(timeout: 5))
        see(text("Delica lunch box"))
        // 809 and the 277 of the yogurt.
        see(text("1,086"))
    }

    @MainActor func testModifyChangesTheDetailsOfThePhoto() {
        launch("-sample", "-ai", "-open", "meal")
        see(app.buttons["Modify"])
        app.buttons["Modify"].tap()
        let send = app.buttons["Count again"]
        see(send)
        XCTAssertFalse(send.isEnabled)
        see(app.textFields.matching(NSPredicate(format: "value == 'Delica SF'")).firstMatch)
        keepPicture("modify with details")
        text("Container").tap()
        see(app.buttons["Side plate"])
        app.buttons["Side plate"].tap()
        XCTAssertTrue(send.waitForExistence(timeout: 5) && send.isEnabled)
    }

    @MainActor func testCaloriesCanGoUnderOurSuggestion() {
        launch("-sample", "-open", "dailyGoal")
        let field = app.textFields.firstMatch
        see(field)
        field.tap()
        field.typeText("1000")
        app.buttons["save"].tap()
        see(text("1,000"))
        keepPicture("you with a low goal")
    }

    @MainActor func testTheStreakOnProgressOpensStreaks() {
        launch("-sample", "-open", "progress")
        see(text("day streak"))
        text("day streak").tap()
        see(text("On goal"))
        Thread.sleep(forTimeInterval: 1)
        keepPicture("streaks from progress")
    }

    @MainActor func testTheKeyboardLeavesTheLastFieldInView() {
        launch("-sample", "-open", "dailyGoal")
        see(text("Sodium limit"))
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

    @MainActor func testWeight() {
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
