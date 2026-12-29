import ActivityKit
import CalorieCore
import SwiftUI
import WidgetKit

struct DayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DayAttributes.self) { context in
            DayPanel(day: context.day)
                .frame(height: 92)
                .padding(16)
                .activityBackgroundTint(.card)
                .activitySystemActionForegroundColor(.ink)
                .widgetURL(DeepLink.today.url)
        } dynamicIsland: { context in
            island(context.day).widgetURL(DeepLink.today.url)
        }
    }

    private func island(_ day: DaySnapshot) -> DynamicIsland {
        DynamicIsland {
            DynamicIslandExpandedRegion(.leading) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(day.number).font(.system(size: 28, weight: .bold)).tracking(-1).monospacedDigit().contentTransition(.numericText())
                    Text(day.isOver ? "calories over" : "calories left").font(.system(size: 13)).foregroundStyle(.muted)
                }
                .foregroundStyle(.ink)
                .padding(.leading, 6)
            }
            DynamicIslandExpandedRegion(.trailing) { CameraLink() }
            DynamicIslandExpandedRegion(.bottom) {
                HStack { Macros(day: day).frame(maxWidth: .infinity) }.padding(.top, 8)
            }
        } compactLeading: {
            smallRing(day)
        } compactTrailing: {
            Text(day.number).font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(.ink)
        } minimal: {
            smallRing(day)
        }
    }

    private func smallRing(_ day: DaySnapshot) -> some View { Ring(day.calories.share, width: 3.5).frame(width: 20, height: 20) }
}

private extension ActivityViewContext<DayAttributes> {
    /// Goes stale at midnight, when a new day begins.
    var day: DaySnapshot { isStale ? state.on(state.day.adding(1)) : state }
}
