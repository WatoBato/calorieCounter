import XCTest

/// Opens every screen with sample data and keeps a picture of it. The pictures are the `screens` artifact of the CI run.
final class ScreenTests: XCTestCase {
    private let screens = [
        "today", "menu", "camera", "barcode", "label", "search", "describe", "exercise", "water", "weight", "meal", "day", "streaks", "milestones",
        "progress", "you", "provider", "dailyGoal", "weightGoal", "personalDetails", "reminders", "export",
    ]

    override func setUp() { continueAfterFailure = true }

    @MainActor func testEveryScreenOpens() {
        for screen in screens { open(["-sample", "-open", screen], name: screen) }
        open(["-sample", "-waiting"], name: "waiting")
        open(["-empty"], name: "start")
    }

    @MainActor private func open(_ arguments: [String], name: String) {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "\(name) did not open")
        Thread.sleep(forTimeInterval: 1.2)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        XCTAssertEqual(app.state, .runningForeground, "\(name) crashed")
        app.terminate()
    }
}
