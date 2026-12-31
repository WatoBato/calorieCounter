import CalorieCore
import Charts
import SwiftUI

/// The line of the weigh-ins, and what they say about the body.
struct WeightProgress: View {
    /// How far back the line goes, in days.
    private enum Span: Int, CaseIterable {
        case month = 30, quarter = 90, year = 365, all = 100_000

        var title: LocalizedStringKey {
            switch self {
            case .month: "30D"
            case .quarter: "90D"
            case .year: "1Y"
            case .all: "All"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @State private var span = Span.quarter
    @State private var showsWeights = false

    var body: some View {
        let history = model.diary.weightHistory
        let points = history.points.filter { $0.day > model.today.adding(-span.rawValue) }
        Group {
            VStack(alignment: .leading, spacing: 16) {
                header
                if points.isEmpty { QuietLine(history.points.isEmpty ? "Nothing logged yet" : "Nothing logged in this time") } else {
                    WeightLine(points: points, today: model.today, isUs: model.settings.units == .us)
                }
                if !history.points.isEmpty { PillPicker(Span.allCases.map { ($0, $0.title) }, selection: $span) }
            }
            .progressCard()
            facts(history)
        }
        .sheet(isPresented: $showsWeights) { WeightsView() }
    }

    private var header: some View {
        HStack {
            Text("Weight progress").font(.system(size: 17, weight: .semibold)).foregroundStyle(.ink)
            Spacer(minLength: 8)
            if let goal = model.weightGoal {
                Text("\(Text(goal.share.formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(.ink).fontWeight(.semibold)) of goal")
                    .smallStyle().padding(.horizontal, 12).frame(height: 28).background(.track, in: .capsule)
            }
        }
    }

    private func facts(_ history: WeightHistory) -> some View {
        VStack(spacing: 0) {
            if let index = bodyMassIndex {
                ValueRow("Body mass index") {
                    HStack(spacing: 5) {
                        Text(index.value.short)
                        Text(index.band.title)
                    }
                }
                Thin()
            }
            if let kcal = model.diary.intake.measuredExpenditure(weights: history, today: model.today) {
                // It can be some 250 calories off, so the last digits would mean nothing.
                ValueRow("Measured burn") { Text("about \(((kcal / 50).rounded() * 50).whole) a day") }
                Thin()
            }
            if !history.points.isEmpty {
                Button { showsWeights = true } label: {
                    ValueRow("All weights") { Icon(.chevron, size: 16).foregroundStyle(.mid) }
                }
                .buttonStyle(.plain)
                Thin()
            }
            ValueRow("Progress photos") {}
            BodyPhotoStrip().padding(.horizontal, -16).padding(.bottom, 16)
        }
        .padding(.horizontal, 16)
        .background(.card)
        .clipShape(.rect(cornerRadius: 26))
    }

    /// Nil under 18, where the bands for adults do not hold.
    private var bodyMassIndex: BodyMassIndex? {
        guard let profile = model.diary.about.profile, let kg = model.diary.weightKg,
              model.today.number - profile.birthDate.number >= 18 * 366 else { return nil }
        return BodyMassIndex(kg: kg, cm: profile.heightCm)
    }
}

/// The weigh-ins as a line up to today, with a dot on the newest. Takes at least one.
private struct WeightLine: View {
    let points: [WeightHistory.Point]
    let today: Day
    let isUs: Bool

    var body: some View {
        Chart {
            ForEach(points, id: \.day) { point in
                LineMark(x: .value("Day", point.day.number), y: .value("Weight", shown(point.kg)))
            }
            .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            .foregroundStyle(Color.ink)
            if let newest = points.last {
                PointMark(x: .value("Day", newest.day.number), y: .value("Weight", shown(newest.kg))).symbol { dot }
            }
        }
        .chartXScale(domain: days, range: .plotDimension(padding: 8))
        .chartYScale(domain: weights)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(Color.line)
                AxisValueLabel(horizontalSpacing: 8) { if let weight = value.as(Double.self) { Text(weight.short).font(.system(size: 12)).foregroundStyle(.muted) } }
            }
        }
        .frame(height: 160)
    }

    private func shown(_ kg: Double) -> Double { isUs ? BodyUnits.pounds(kilograms: kg) : kg }

    private var dot: some View { Circle().fill(Color.ink).frame(width: 11, height: 11).padding(3).background(Color.card, in: .circle) }

    private var days: ClosedRange<Int> { min(points[0].day.number, today.number - 1)...max(points[points.count - 1].day.number, today.number) }

    private var weights: ClosedRange<Double> {
        let kgs = points.map { shown($0.kg) }
        let (low, high) = (kgs.min() ?? 0, kgs.max() ?? 0)
        let room = max(0.5, (high - low) * 0.2)
        return (low - room)...(high + room)
    }
}

private extension BodyMassIndex.Band {
    var title: LocalizedStringKey {
        switch self {
        case .underweight: "underweight"
        case .healthy: "healthy"
        case .overweight: "overweight"
        case .obese: "obese"
        }
    }
}
