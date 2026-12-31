import SwiftUI
import WidgetKit

// Parts that the widgets and the Live Activity share.

extension DaySnapshot {
    var isOver: Bool { caloriesLeft.rounded() < 0 }
    /// Calories left, or how many too many.
    var number: String { abs(caloriesLeft).whole }
    /// Zero to one, as a gauge needs it.
    var filled: Double { min(1, max(0, calories.share)) }
}

/// Today's ring with the calories left.
struct CaloriesRing: View {
    let day: DaySnapshot
    let width: CGFloat

    var body: some View {
        Ring(day.calories.share, width: width)
            .widgetAccentable()
            .overlay {
                VStack(spacing: 0) {
                    Text(day.number).font(.system(size: width * 2.5, weight: .bold)).tracking(-width / 12).monospacedDigit()
                        .contentTransition(.numericText())
                    Text(day.isOver ? "calories over" : "calories left").font(.system(size: 11)).foregroundStyle(.muted)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, width + 5)
            }
            .foregroundStyle(.ink)
            .aspectRatio(1, contentMode: .fit)
    }
}

/// Protein, carbs and fat. The stack around it says how they stand.
struct Macros: View {
    let day: DaySnapshot

    var body: some View {
        macro(.protein, day.protein)
        macro(.carbs, day.carbs)
        macro(.fat, day.fat)
    }

    private func macro(_ icon: IconName, _ part: DaySnapshot.Part) -> some View {
        HStack(spacing: 7) {
            Icon(icon, size: 20).foregroundStyle(icon.color)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(part.eaten.whole).font(.system(size: 15, weight: .semibold)).contentTransition(.numericText())
                Text("/ \(part.goal.whole) g").font(.system(size: 12)).foregroundStyle(.muted)
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(.ink)
    }
}

/// The round plus. It opens the camera.
struct CameraLink: View {
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        // Tinted and clear widgets draw every solid colour white, so there the disc is see-through.
        let isSolid = mode == .fullColor
        Link(destination: DeepLink.camera.url) {
            Icon(.plus, size: 22).foregroundStyle(isSolid ? Color.onInk : .ink)
                .frame(width: 44, height: 44)
                .background(Color.ink.opacity(isSolid ? 1 : 0.2), in: .circle)
        }
    }
}

/// The ring, the macros and the plus in one row.
struct DayPanel: View {
    let day: DaySnapshot

    var body: some View {
        HStack(spacing: 14) {
            CaloriesRing(day: day, width: 11).layoutPriority(1)
            VStack(alignment: .leading, spacing: 10) { Macros(day: day) }.frame(maxWidth: .infinity, alignment: .leading)
            CameraLink().frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}
