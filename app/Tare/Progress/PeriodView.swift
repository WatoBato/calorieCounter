import CalorieCore
import Charts
import SwiftUI

/// Calories by day, a week or a month at a time. The numbers follow the days in view.
struct PeriodView: View {
    let log: IntakePages
    /// Days in view.
    let span: Int
    @Environment(AppModel.self) private var model
    /// The left edge of the chart, in days from its start.
    @State private var position: Double

    init(log: IntakePages, span: Int) {
        self.log = log
        self.span = span
        _position = State(initialValue: Double(log.bars.count - span))
    }

    /// The week that the chart is nearest to.
    private var week: Int { Int(min(Double(log.pages.count - 1), max(0, (position / 7).rounded()))) }
    private var page: IntakePages.Page { log.pages[week] }

    var body: some View {
        if log.pages.isEmpty {
            QuietLine("Nothing logged yet")
        } else {
            VStack(spacing: 18) {
                header
                chart
                tiles
            }
        }
    }

    private var header: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(page.average?.kcal.whole ?? "–").bigNumberStyle(48).foregroundStyle(.ink).minimumScaleFactor(0.5)
                Text("calories a day")
            }
            Spacer()
            Text((noon(page.first)..<noon(page.last)).formatted(.interval.day().month(.abbreviated)))
                .monospacedDigit().minimumScaleFactor(0.7)
        }
        .font(.system(size: 17)).foregroundStyle(.muted).lineLimit(1)
        .contentTransition(.numericText())
        .animation(.snappy, value: page)
    }

    private var tiles: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                NumberTile(grams(page.average?.protein), "protein", icon: .protein)
                NumberTile(grams(page.average?.carbs), "carbs", icon: .carbs)
                NumberTile(grams(page.average?.fat), "fat", icon: .fat)
            }
            HStack(spacing: 10) {
                NumberTile(String(localized: "\(page.logged) of \(span)"), "days logged")
                NumberTile(daysOnGoal, "days on goal")
            }
        }
        .contentTransition(.numericText())
        .animation(.snappy, value: page)
    }

    private var daysOnGoal: String {
        page.finished > 0 && page.goalKcal != nil ? String(localized: "\(page.onGoal) of \(page.finished)") : "–"
    }

    private func grams(_ grams: Double?) -> String { grams.map { String(localized: "\($0.whole) g") } ?? "–" }

    private func noon(_ day: Day) -> Date { day.noon(in: model.calendar) }

    // MARK: The chart

    /// Only the days in view and one view to each side are drawn, so that years pan as smoothly as a month.
    private var near: Range<Int> { max(0, week * 7 - span)..<min(log.bars.count, week * 7 + 2 * span) }
    /// Every day of a week, and one day in each week of a month.
    private var labelled: [Double] { near.filter { span == 7 || $0 % 7 == 3 }.map { Double($0) + 0.5 } }
    private var top: Double { log.highestKcal * 1.16 }

    private var chart: some View {
        Chart {
            ForEach(near, id: \.self) { index in bar(index) }
            if let goal = page.goalKcal {
                RuleMark(y: .value("Goal", Double(goal)))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 5]))
                    .foregroundStyle(Color.muted)
            }
        }
        .chartXScale(domain: 0...Double(log.bars.count))
        .chartYScale(domain: 0...top)
        .chartScrollableAxes(.horizontal)
        .chartXVisibleDomain(length: Double(span))
        .chartScrollPosition(x: $position)
        .chartScrollTargetBehavior(.valueAligned(unit: 7.0))
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: labelled) { value in
                AxisValueLabel(anchor: .top, collisionResolution: .disabled, verticalSpacing: 9) {
                    if let x = value.as(Double.self) { Text(label(Int(x))).font(.system(size: 13)).foregroundStyle(.muted) }
                }
            }
        }
        .frame(height: 186)
    }

    /// Today is grey, as it is still open. A day with nothing logged is a stub.
    private func bar(_ index: Int) -> some ChartContent {
        let kcal = log.bars[index].kcal
        let isToday = index == log.bars.count - 1
        return BarMark(
            x: .value("Day", Double(index) + 0.5), yStart: .value("Calories", 0.0), yEnd: .value("Calories", min(top, max(top / 32, kcal))),
            width: .fixed(span == 7 ? 30 : 7)
        )
        .foregroundStyle(kcal == 0 ? Color.track : isToday ? Color.mid : Color.ink)
        .cornerRadius(kcal == 0 ? 2.5 : span == 7 ? 7 : 3.5)
    }

    private func label(_ index: Int) -> String {
        noon(log.bars[index].day).formatted(span == 7 ? Date.FormatStyle.dateTime.weekday(.narrow) : Date.FormatStyle.dateTime.day())
    }
}
