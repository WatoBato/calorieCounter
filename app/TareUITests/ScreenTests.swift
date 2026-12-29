import XCTest

/// Opens every screen with sample data and keeps a picture of it. The pictures are the `screens` artifact of the CI run.
final class ScreenTests: XCTestCase {
    private let screens = [
        "today", "menu", "camera", "search", "describe", "exercise", "water", "weight", "meal", "day", "streaks", "milestones",
        "progress", "you", "provider", "dailyGoal", "weightGoal", "personalDetails", "reminders", "export",
    ]

    override func setUp() { continueAfterFailure = true }

    @MainActor func testScreensInLight() {
        for screen in screens + ["barcode", "label"] { open(["-sample", "-open", screen], name: screen) }
        open(["-sample", "-waiting"], name: "waiting")
        open(["-empty"], name: "start")
    }

    @MainActor func testScreensInDark() {
        for screen in screens { open(["-sample", "-dark", "-open", screen], name: "\(screen)Dark") }
        open(["-sample", "-dark", "-waiting"], name: "waitingDark")
    }

    @MainActor func testViewsInsideScreens() {
        for (screen, button) in [("progress", "Month"), ("progress", "Weight"), ("meal", "Label"), ("search", "Saved"), ("search", "My foods")] {
            let app = open(["-sample", "-open", screen], name: "\(screen) \(button)", tapping: button)
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    @MainActor @discardableResult private func open(_ arguments: [String], name: String, tapping button: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "\(name) did not open")
        if let button { app.buttons[button].firstMatch.tap() }
        Thread.sleep(forTimeInterval: 0.9)
        keepPicture(app, name)
        XCTAssertEqual(app.state, .runningForeground, "\(name) crashed")
        return app
    }
}

extension XCTestCase {
    @MainActor func keepPicture(_ app: XCUIApplication, _ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
