import SwiftUI
import WidgetKit

@main
struct TareWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        StreakWidget()
        DayLiveActivity()
        CameraControl()
    }
}

/// Opens the camera from Control Center, the Lock Screen or the Action button.
struct CameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "camera") {
            ControlWidgetButton(action: OpenCamera()) { Label("Log a meal", systemImage: "camera") }
        }
        .displayName("Log a meal")
    }
}
