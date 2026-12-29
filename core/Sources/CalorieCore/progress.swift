import Foundation

public struct WeightEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    /// The day where the user was, so later travel cannot move it.
    public let day: StreakTracker.Day
    public var kg: Double

    public init(id: UUID = UUID(), date: Date, kg: Double, calendar: Calendar) {
        self.id = id
        self.date = date
        day = StreakTracker.Day(date, calendar: calendar)
        self.kg = kg
    }
}

/// Weigh-ins, one a day, with a smoothed line through them.
public struct WeightHistory: Sendable {
    public struct Point: Equatable, Sendable {
        public let day: StreakTracker.Day
        public let kg: Double
        public let trendKg: Double
    }

    public enum Window: CaseIterable, Sendable {
        case days3, days7, days14, days30, days90, allTime

        public var days: Int? {
            switch self {
            case .days3: 3
            case .days7: 7
            case .days14: 14
            case .days30: 30
            case .days90: 90
            case .allTime: nil
            }
        }
    }

    /// Oldest first.
    public let points: [Point]

    /// Share of the gap to a new weight that the trend closes in a day.
    static let smoothing = 0.2
    /// Days of weights and meals that rates are worked out from.
    static let rateDays = 28
    static let leastRateDays = 14

    /// The last weigh-in of a day stands for that day.
    public init(_ entries: [WeightEntry]) {
        var points: [Point] = []
        for entry in entries.sorted(by: { ($0.day, $0.date) < ($1.day, $1.date) }) {
            let day = entry.day
            if points.last?.day == day { points.removeLast() }
            guard let last = points.last else {
                points.append(Point(day: day, kg: entry.kg, trendKg: entry.kg))
                continue
            }
            let gap = Double(day.number - last.day.number)
            let share = 1 - pow(1 - Self.smoothing, gap)
            points.append(Point(day: day, kg: entry.kg, trendKg: last.trendKg + share * (entry.kg - last.trendKg)))
        }
        self.points = points
    }

    /// Change in the trend up to `today`. `nil` if the weigh-ins do not reach back that far or none fall inside the window.
    public func change(over window: Window, today: StreakTracker.Day) -> Double? {
        let past = points.filter { $0.day <= today }
        guard let first = past.first, let last = past.last else { return nil }
        guard let days = window.days else { return past.count > 1 ? last.trendKg - first.trendKg : nil }
        let start = today.adding(-days)
        guard last.day > start, let next = past.firstIndex(where: { $0.day >= start }) else { return nil }
        if past[next].day == start { return last.trendKg - past[next].trendKg }
        guard next > 0 else { return nil }
        let (before, after) = (past[next - 1], past[next])
        let share = Double(start.number - before.day.number) / Double(after.day.number - before.day.number)
        return last.trendKg - (before.trendKg + share * (after.trendKg - before.trendKg))
    }

    /// How much of the way from `startKg` to `goalKg` the trend has come by `today`, 0 to 1.
    public func goalShare(startKg: Double, goalKg: Double, today: StreakTracker.Day) -> Double? {
        guard let now = points.last(where: { $0.day <= today })?.trendKg, startKg != goalKg else { return nil }
        return min(max((startKg - now) / (startKg - goalKg), 0), 1)
    }

    /// The day the last four weeks' line meets the goal. `nil` if it is not heading there, or is over five years off.
    public func goalDate(goalKg: Double, today: StreakTracker.Day) -> StreakTracker.Day? {
        guard let line = line(today: today) else { return nil }
        let days = (goalKg - line.kgToday) / line.kgPerDay
        guard days > 0, days <= 5 * 365 else { return nil }
        return today.adding(Int(days.rounded()))
    }

    /// Least-squares line through the weigh-ins of the last four weeks. `nil` if they span under 14 days.
    /// The smoothed trend starts out days behind, so over two weeks it would hide part of the change. This does not.
    func line(today: StreakTracker.Day) -> (kgPerDay: Double, kgToday: Double, spread: Double)? {
        let recent = recent(today: today)
        guard let first = recent.first, let last = recent.last,
              last.day.number - first.day.number >= Self.leastRateDays else { return nil }
        // x is days from today.
        let xs = recent.map { Double($0.day.number - today.number) }
        let meanX = xs.reduce(0, +) / Double(xs.count)
        let meanKg = recent.reduce(0) { $0 + $1.kg } / Double(xs.count)
        let spread = xs.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
        let slope = zip(xs, recent).reduce(0) { $0 + ($1.0 - meanX) * ($1.1.kg - meanKg) } / spread
        return (slope, meanKg - slope * meanX, spread)
    }

    fileprivate func recent(today: StreakTracker.Day) -> [Point] {
        points.filter { $0.day >= today.adding(-Self.rateDays) && $0.day <= today }
    }
}

public struct BodyMassIndex: Equatable, Sendable {
    /// WHO adult bands.
    public enum Band: String, Sendable { case underweight, healthy, overweight, obese }

    public let value: Double

    public init(kg: Double, cm: Double) { value = kg / (cm / 100 * (cm / 100)) }

    public var band: Band {
        switch value {
        case ..<18.5: .underweight
        case ..<25: .healthy
        case ..<30: .overweight
        default: .obese
        }
    }
}

/// Food eaten, added up by the day it was logged on.
public struct IntakeHistory: Sendable {
    public struct Day: Equatable, Identifiable, Sendable {
        public let day: StreakTracker.Day
        /// `nil` when nothing was logged.
        public let total: Nutrients?

        public var id: Int { day.number }
        /// Water, black coffee and diet drinks alone don't make a day of food. Eight large coffees have about 50 kcal.
        var hasFood: Bool { (total?.kcal ?? 0) >= 50 }
        // Parts of a stacked bar, in kcal.
        public var proteinKcal: Double { 4 * (total?.protein ?? 0) }
        public var carbsKcal: Double { 4 * (total?.carbs ?? 0) }
        public var fatKcal: Double { 9 * (total?.fat ?? 0) }
    }

    /// Energy in a kilogram of body weight gained or lost: the usual 3,500 kcal a pound, rounded.
    public static let kcalPerKg = 7700.0

    /// Sum of squared days between the weigh-ins and their mean day: 15 daily weigh-ins or 4 weekly ones pass.
    /// If body water moves the scale by 0.5 kg, this holds the error it causes to about 250 kcal a day. Our own choice.
    static let leastSpread = 240.0
    /// Few adults burn less or more than this for weeks. Our own choice.
    static let likelyBurn = 1000.0...6000.0

    private let totals: [StreakTracker.Day: Nutrients]

    public init(_ eaten: [(day: StreakTracker.Day, nutrients: Nutrients)]) {
        totals = Dictionary(eaten.map { ($0.day, $0.nutrients) }, uniquingKeysWith: +)
    }

    /// Every day from `first` to `last`, both included, logged or not.
    public func days(from first: StreakTracker.Day, through last: StreakTracker.Day) -> [Day] {
        guard first <= last else { return [] }
        return (first.number...last.number).map {
            let day = StreakTracker.Day(number: $0)
            return Day(day: day, total: totals[day])
        }
    }

    /// Mean of the days with food logged. `nil` if there are none.
    public func averageKcal(from first: StreakTracker.Day, through last: StreakTracker.Day) -> Double? {
        let logged = days(from: first, through: last).filter(\.hasFood).compactMap { $0.total?.kcal }
        return logged.isEmpty ? nil : logged.reduce(0, +) / Double(logged.count)
    }

    /// Daily kcal burned: what was eaten, less what went into body weight, over the last four weeks.
    /// Needs weigh-ins 14 days apart, enough of them to see past body water, and 14 days of food logged between them.
    /// Days with no food logged count as average days. `nil` when the answer is not a likely one, as after a mistyped weight.
    public func measuredExpenditure(weights: WeightHistory, today: StreakTracker.Day) -> Double? {
        let recent = weights.recent(today: today)
        guard let line = weights.line(today: today), line.spread >= Self.leastSpread, let first = recent.first, let last = recent.last
        else { return nil }
        // Food eaten on the last weigh-in day does not show in that weight.
        let end = last.day.adding(-1)
        let logged = days(from: first.day, through: end).filter(\.hasFood).count
        guard logged >= WeightHistory.leastRateDays, let eaten = averageKcal(from: first.day, through: end) else { return nil }
        let burned = eaten - line.kgPerDay * Self.kcalPerKg
        return Self.likelyBurn.contains(burned) ? burned : nil
    }
}
