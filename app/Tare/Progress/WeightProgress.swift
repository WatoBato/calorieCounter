import CalorieCore
import Charts
import SwiftUI

/// The newest weight, its line, how far the goal is, and what the weigh-ins say about the body.
struct WeightProgress: View {
    /// How far back the line goes, in days.
    private enum Span: Int, CaseIterable {
        case month = 30, quarter = 90, year = 365, all = 100_000

        var title: LocalizedStringKey {
            switch self {
            case .month: "30 days"
            case .quarter: "90 days"
            case .year: "1 year"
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
        VStack(alignment: .leading, spacing: 0) {
            header(hasWeights: !history.points.isEmpty)
            Group {
                if points.isEmpty { QuietLine(history.points.isEmpty ? "Nothing logged yet" : "Nothing logged in this time") } else {
                    WeightLine(points: points, today: model.today)
                }
            }
            .padding(.top, 18)
            VStack(spacing: 10) {
                goal(history)
                facts(history)
            }
            .padding(.top, 24)
        }
        .sheet(isPresented: $showsWeights) { WeightsView() }
    }

    private func header(hasWeights: Bool) -> some View {
        HStack(spacing: 14) {
            if let kg = model.diary.weightKg {
                let weight = model.shown(weightKg: kg)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(weight.number).bigNumberStyle(48).foregroundStyle(.ink).contentTransition(.numericText())
                    Text(weight.unit)
                }
            }
            RoundButton(.plus) { model.panel = .weight }.foregroundStyle(.ink)
            Spacer(minLength: 0)
            if hasWeights { spanMenu }
        }
        .font(.system(size: 17)).foregroundStyle(.muted)
        .animation(.snappy, value: model.diary.weightKg)
    }

    private var spanMenu: some View {
        Menu {
            Picker("Time", selection: $span.animation(.snappy)) {
                ForEach(Span.allCases, id: \.self) { Text($0.title) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(span.title)
                Icon(.chevron, size: 16).rotationEffect(.degrees(90))
            }
            .foregroundStyle(.muted).frame(height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// Without a date when the last four weeks do not lead to the goal, and empty without a goal.
    @ViewBuilder private func goal(_ history: WeightHistory) -> some View {
        if let plan = model.diary.about.plan, plan.goal != .maintain, let target = model.diary.about.profile?.targetWeightKg,
           let kg = model.diary.weightKg {
            let left = max(0, plan.goal == .lose ? kg - target : target - kg)
            let weight = model.shown(weightKg: left)
            HStack(spacing: 10) {
                NumberTile("\(weight.number) \(weight.unit)", "to your goal")
                if left > 0, let day = history.goalDate(goalKg: target, today: model.today) { NumberTile(about(day), "at this pace") }
            }
        }
    }

    /// "Late July", or "Jul 2028" for a day that is far off.
    private func about(_ day: Day) -> String {
        let date = day.noon(in: model.calendar)
        if day > model.today.adding(300) { return date.formatted(.dateTime.month(.abbreviated).year()) }
        let month = date.formatted(.dateTime.month(.wide))
        switch model.calendar.component(.day, from: date) {
        case ...10: return String(localized: "Early \(month)")
        case ...20: return String(localized: "Mid \(month)")
        default: return String(localized: "Late \(month)")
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
        .background(.tile)
        .clipShape(.rect(cornerRadius: 24))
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

    var body: some View {
        VStack(spacing: 0) {
            Chart {
                ForEach(points, id: \.day) { point in
                    LineMark(x: .value("Day", point.day.number), y: .value("Weight", point.kg))
                }
                .lineStyle(StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .foregroundStyle(Color.ink)
                if let newest = points.last {
                    PointMark(x: .value("Day", newest.day.number), y: .value("Weight", newest.kg)).symbol { dot }
                }
            }
            .chartXScale(domain: days, range: .plotDimension(padding: 8))
            .chartYScale(domain: weights)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 178)
            Thin()
        }
    }

    private var dot: some View { Circle().fill(Color.ink).frame(width: 11, height: 11).padding(3).background(Color.base, in: .circle) }

    private var days: ClosedRange<Int> { min(points[0].day.number, today.number - 1)...max(points[points.count - 1].day.number, today.number) }

    private var weights: ClosedRange<Double> {
        let kgs = points.map(\.kg)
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

extension AppModel {
    /// A body weight in the user's units: "74.6" and "kg".
    func shown(weightKg kg: Double) -> (number: String, unit: String) {
        settings.units == .us ? (BodyUnits.pounds(kilograms: kg).short, "lb") : (kg.short, "kg")
    }
}
