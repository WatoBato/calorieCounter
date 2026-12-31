import CalorieCore
import SwiftUI

/// The average and the bars of a week or a month, in the colours of the macros. The numbers follow the days in view.
struct PeriodView: View {
    let log: IntakePages
    /// Days in view, in whole weeks.
    let span: Int
    @Environment(AppModel.self) private var model
    /// The first week in view. Nil is the newest page.
    @State private var first: Int?

    private var week: Int { min(log.pages.count - 1, max(0, first ?? .max)) }
    private var page: IntakePages.Page { log.pages[week] }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Daily average calories").font(.system(size: 17, weight: .semibold)).foregroundStyle(.ink)
                Spacer(minLength: 8)
                if !log.pages.isEmpty {
                    Text((noon(page.first)..<noon(page.last)).formatted(.interval.day().month(.abbreviated))).smallStyle().monospacedDigit()
                }
            }
            if log.pages.isEmpty {
                QuietLine("Nothing logged yet")
            } else {
                average.contentTransition(.numericText()).animation(.snappy, value: page)
                HStack(alignment: .top, spacing: 8) {
                    scale
                    chart
                }
                macros.contentTransition(.numericText()).animation(.snappy, value: page)
            }
        }
        .lineLimit(1)
    }

    private var average: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(page.average?.kcal.whole ?? "–").bigNumberStyle(40).foregroundStyle(.ink)
                Text("cal").font(.system(size: 15))
                if let change {
                    HStack(spacing: 2) {
                        Image(systemName: change < 0 ? "arrow.down" : "arrow.up").font(.system(size: 12, weight: .bold))
                        Text(abs(change).formatted(.percent.precision(.fractionLength(0)))).font(.system(size: 15, weight: .semibold))
                    }
                    .padding(.leading, 4)
                }
            }
            if page.finished > 0, page.goalKcal != nil { Text("\(page.onGoal) of \(page.finished) days on goal").font(.system(size: 13)) }
        }
        .foregroundStyle(.muted).monospacedDigit()
    }

    /// Against the week or month before. Nil when either has no finished day, or when they are as good as equal.
    private var change: Double? {
        let before = week - span / 7
        guard before >= 0, let now = page.average?.kcal, let then = log.pages[before].average?.kcal, then > 0 else { return nil }
        let change = now / then - 1
        return abs(change) < 0.005 ? nil : change
    }

    /// The averages, which also say what the colours in the bars mean.
    private var macros: some View {
        HStack(spacing: 0) {
            macro(.protein, page.average?.protein, "Protein")
            Spacer(minLength: 4)
            macro(.carbs, page.average?.carbs, "Carbs")
            Spacer(minLength: 4)
            macro(.fat, page.average?.fat, "Fat")
        }
    }

    private func macro(_ icon: IconName, _ grams: Double?, _ name: LocalizedStringKey) -> some View {
        HStack(spacing: 5) {
            Icon(icon, size: 20).foregroundStyle(icon.color)
            Text(grams.map { String(localized: "\($0.whole) g") } ?? "–").font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(.ink)
            Text(name).smallStyle()
        }
    }

    private func noon(_ day: Day) -> Date { day.noon(in: model.calendar) }

    // MARK: The chart

    /// Without the days below it.
    private static let height = 170.0
    private var top: Double { log.highestKcal * 1.06 }

    /// Two or three round numbers from zero up.
    private var steps: [Double] {
        let step = [250.0, 500, 1000, 2000, 5000].first { top / $0 < 3.2 } ?? 10_000
        return Array(stride(from: 0, through: top, by: step))
    }

    private var scale: some View {
        ZStack(alignment: .topTrailing) {
            ForEach(steps, id: \.self) { step in
                Text(step.whole).font(.system(size: 12)).monospacedDigit().foregroundStyle(.muted).fixedSize()
                    .frame(height: 16).offset(y: y(step) - 8)
            }
        }
        .frame(height: Self.height, alignment: .top)
    }

    /// Our own bars in a scroll view. Swift Charts can lose the place it starts at, and then shows none.
    private var chart: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(0..<log.bars.count / 7, id: \.self) { week in
                    HStack(spacing: 0) { ForEach(week * 7..<week * 7 + 7, id: \.self) { column($0) } }
                        .containerRelativeFrame(.horizontal, count: span / 7, spacing: 0)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $first, anchor: .leading)
        .defaultScrollAnchor(.trailing)
        .scrollIndicators(.hidden)
        .frame(height: Self.height + 26)
        .background(alignment: .top) { ForEach(steps, id: \.self) { line(at: $0, .line, StrokeStyle(lineWidth: 1)) } }
        .overlay(alignment: .top) {
            if let goal = page.goalKcal {
                line(at: Double(goal), .muted, StrokeStyle(lineWidth: 1.5, dash: [3, 5])).allowsHitTesting(false).animation(.snappy, value: goal)
            }
        }
    }

    private func y(_ kcal: Double) -> Double { Self.height * (1 - kcal / top) }

    private func line(at kcal: Double, _ color: Color, _ style: StrokeStyle) -> some View {
        GeometryReader { space in
            Path { $0.addLines([.zero, CGPoint(x: space.size.width, y: 0)]) }.stroke(color, style: style)
        }
        .frame(height: 1).offset(y: y(kcal))
    }

    /// A day: its bar, and its name. A month names one day of each week.
    private func column(_ index: Int) -> some View {
        VStack(spacing: 8) {
            bar(index).frame(height: Self.height, alignment: .bottom)
            Text(span == 7 || index % 7 == 3 ? label(index) : "").font(.system(size: 13)).foregroundStyle(.muted).fixedSize().frame(width: 0, height: 18)
        }
        .frame(maxWidth: .infinity)
    }

    /// Fat, carbs and protein from the bottom up. Today is paler, as it is still open. A day with nothing logged is a stub.
    private func bar(_ index: Int) -> some View {
        let day = log.bars[index]
        let points = Self.height / max(top, day.kcal, 1)
        let (protein, carbs, fat) = (day.proteinKcal * points, day.carbsKcal * points, day.fatKcal * points)
        let corner = span == 7 ? 6.0 : 2.5
        return VStack(spacing: 0) {
            if protein + carbs + fat > 0 {
                part(protein, .protein, isTop: true)
                part(carbs, .carbs, isTop: protein <= 0)
                part(fat, .fat, isTop: protein + carbs <= 0)
            } else {
                // Nothing logged, or only food that says nothing of its macros, such as a beer.
                part(max(4, day.kcal * points), day.kcal > 0 ? .mid : .track, isTop: true)
            }
        }
        .frame(width: span == 7 ? 28 : 6)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: corner, topTrailingRadius: corner))
        .opacity(index == log.bars.count - 1 ? 0.5 : 1)
    }

    /// One colour of a bar, with a thin gap to the one above it.
    private func part(_ height: Double, _ color: Color, isTop: Bool) -> some View {
        color.padding(.top, isTop ? 0 : min(1.5, height)).frame(height: height)
    }

    private func label(_ index: Int) -> String {
        noon(log.bars[index].day).formatted(span == 7 ? Date.FormatStyle.dateTime.weekday(.narrow) : Date.FormatStyle.dateTime.day())
    }
}
