import XCTest

/// Opens every screen with sample data and keeps a picture of it. The pictures are the `screens` artifact of the CI run.
/// Slow, so CI runs it only when the commit message has [pictures].
final class ScreenTests: XCTestCase {
    private let screens = [
        "today", "menu", "camera", "barcode", "label", "search", "describe", "exercise", "water", "weight", "meal", "day", "streaks", "milestones",
        "progress", "you", "provider", "dailyGoal", "weightGoal", "personalDetails", "reminders", "export",
    ]
    /// A button to tap on a screen, for what lies behind it.
    private let views = [("progress", "Month"), ("progress", "Weight"), ("meal", "Label"), ("search", "Saved"), ("search", "My foods")]

    override func setUp() { continueAfterFailure = true }

    @MainActor func testScreensInLight() {
        keepPictures(["-sample", "-waiting"], ending: "")
        let app = XCUIApplication()
        app.launchArguments = ["-empty"]
        app.launch()
        keepPicture(app, "start")
    }

    @MainActor func testScreensInDark() { keepPictures(["-sample", "-waiting", "-dark"], ending: "Dark") }

    @MainActor private func keepPictures(_ arguments: [String], ending: String) {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        for screen in screens { keepPicture(of: screen, tapping: nil, in: app, ending: ending) }
        for (screen, button) in views { keepPicture(of: screen, tapping: button, in: app, ending: ending) }
    }

    @MainActor private func keepPicture(of screen: String, tapping button: String?, in app: XCUIApplication, ending: String) {
        app.open(URL(string: "dev.transbay.tare://\(screen)")!)
        Thread.sleep(forTimeInterval: 1.5)
        if let button {
            app.buttons[button].firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.8)
        }
        keepPicture(app, screen + (button.map { " \($0)" } ?? "") + ending)
        XCTAssertEqual(app.state, .runningForeground, "\(screen) crashed")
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
