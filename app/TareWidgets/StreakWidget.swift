import SwiftUI
import WidgetKit

/// Days logged in a row, and days on goal in a row.
struct StreakWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "streaks", provider: DayProvider()) { entry in
            VStack(alignment: .leading, spacing: 12) {
                streak(.streak, entry.day.loggingStreak, "Logging")
                streak(.target, entry.day.goalStreak, "On goal")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.card, for: .widget)
            .widgetURL(DeepLink.today.url)
        }
        .configurationDisplayName("Streaks")
        .description("Days in a row.")
        .supportedFamilies([.systemSmall])
    }

    private func streak(_ icon: IconName, _ days: Int, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Icon(icon, size: 28).widgetAccentable()
            VStack(alignment: .leading, spacing: 0) {
                Text(days, format: .number).font(.system(size: 28, weight: .bold)).tracking(-1).monospacedDigit().contentTransition(.numericText())
                Text(title).font(.system(size: 13)).foregroundStyle(.muted)
            }
        }
        .foregroundStyle(.ink)
    }
}
