import SwiftUI
import WidgetKit

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: DayProvider()) { entry in
            TodayWidgetView(day: entry.day)
                .containerBackground(.card, for: .widget)
                .widgetURL(DeepLink.today.url)
        }
        .configurationDisplayName("Today")
        .description("Calories left today.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct TodayWidgetView: View {
    let day: DaySnapshot
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemMedium: DayPanel(day: day)
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: Text(day.isOver ? "\(day.number) calories over" : "\(day.number) calories left")
        default: CaloriesRing(day: day, width: 13)
        }
    }

    private var circular: some View {
        Gauge(value: day.filled) { EmptyView() } currentValueLabel: {
            VStack(spacing: -2) {
                Text(day.number).font(.system(size: 16, weight: .bold))
                Text(day.isOver ? "over" : "left").font(.system(size: 10))
            }
            .lineLimit(1).minimumScaleFactor(0.6)
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetAccentable()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(day.number).font(.system(size: 22, weight: .bold))
                Text(day.isOver ? "calories over" : "calories left").font(.system(size: 14))
            }
            Gauge(value: day.filled) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity).widgetAccentable()
            HStack(spacing: 12) {
                macro(.protein, day.protein.eaten)
                macro(.carbs, day.carbs.eaten)
                macro(.fat, day.fat.eaten)
            }
            .font(.system(size: 13))
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func macro(_ icon: IconName, _ grams: Double) -> some View {
        HStack(spacing: 3) {
            Icon(icon, size: 14)
            Text(grams.whole)
        }
    }
}
