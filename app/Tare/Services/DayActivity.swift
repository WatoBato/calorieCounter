import ActivityKit
import CalorieCore
import WidgetKit

/// Keeps the widgets and the Live Activity in step with the diary. iOS limits how often both may change, so equal numbers change nothing.
enum DayActivity {
    /// What the widgets show.
    private static var shown: DaySnapshot?

    static func update(_ snapshot: DaySnapshot, isOn: Bool) {
        if snapshot != shown {
            shown = snapshot
            WidgetCenter.shared.reloadAllTimelines()
        }
        let activities = Activity<DayAttributes>.activities
        let current = activities.first { isOn && [.active, .stale].contains($0.activityState) && $0.content.state.day == snapshot.day }
        for activity in activities where activity.id != current?.id { Task { await activity.end(nil, dismissalPolicy: .immediate) } }

        let content = ActivityContent(state: snapshot, staleDate: snapshot.day.adding(1).start(in: .autoupdatingCurrent))
        if let current {
            if current.content.state != snapshot { Task { await current.update(content) } }
        } else if isOn {
            // Fails in the background, and when the user has turned Live Activities off for the app.
            _ = try? Activity.request(attributes: DayAttributes(), content: content)
        }
    }
}
