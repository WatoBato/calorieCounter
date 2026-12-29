import Foundation

/// Logging streaks, worked out from the days with food logged.
public struct StreakTracker: Equatable, Sendable {
    /// A date on the wall calendar, with no time or zone. Save one when food is logged, in the
    /// phone's zone at that moment, so later travel cannot move the meal to another day.
    public struct Day: Hashable, Comparable, Codable, Sendable {
        /// Days since 1 January 1970.
        public let number: Int

        public init(number: Int) { self.number = number }

        public init(_ date: Date, calendar: Calendar) {
            let offset = Double(calendar.timeZone.secondsFromGMT(for: date))
            number = Int(((date.timeIntervalSince1970 + offset) / 86_400).rounded(.down))
        }

        public func adding(_ days: Int) -> Day { Day(number: number + days) }

        /// Noon on this day in the calendar's zone, for labels.
        public func noon(in calendar: Calendar) -> Date {
            let utcNoon = Date(timeIntervalSince1970: Double(number) * 86_400 + 43_200)
            return utcNoon.addingTimeInterval(-Double(calendar.timeZone.secondsFromGMT(for: utcNoon)))
        }

        public static func < (left: Day, right: Day) -> Bool { left.number < right.number }

        /// Months since year 0.
        fileprivate var month: Int {
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = TimeZone(secondsFromGMT: 0)!
            let parts = gregorian.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(number) * 86_400))
            return parts.year! * 12 + parts.month!
        }

        /// 1 is Sunday, as in `Calendar`. Day 0 was a Thursday.
        fileprivate var weekday: Int { ((number + 4) % 7 + 7) % 7 + 1 }
    }

    public struct WeekDay: Equatable, Sendable, Identifiable {
        public let day: Day
        public let isLogged: Bool
        public let isFrozen: Bool
        public let isToday: Bool
        public var id: Int { day.number }
    }

    /// Days logged in a row, up to today or, while today is still open, up to yesterday.
    /// A frozen day keeps the streak but adds nothing to it.
    public let current: Int
    public let longest: Int
    /// Nothing logged yet today. The streak is safe until the day ends.
    public let todayIsOpen: Bool
    /// The calendar week that holds today.
    public let week: [WeekDay]
    /// Missed days covered by the free freeze.
    public let frozenDays: Set<Day>
    public let hasFreezeThisMonth: Bool

    /// Each month has one freeze. It covers a missed day by itself, and is spent only if that saves the streak.
    /// Days after today are left out.
    public init(loggedDays: Set<Day>, now: Date, calendar: Calendar) {
        let today = Day(now, calendar: calendar)
        var frozen: Set<Day> = []
        var spentMonths: Set<Int> = []

        func freeze(from first: Day, upTo end: Day) -> Bool {
            // Two missed days can only be covered when a month ends between them.
            guard end.number - first.number <= 2 else { return false }
            let missed = (first.number..<end.number).map(Day.init(number:))
            let months = Set(missed.map(\.month))
            guard months.count == missed.count, months.isDisjoint(with: spentMonths) else { return false }
            frozen.formUnion(missed)
            spentMonths.formUnion(months)
            return true
        }

        var run = 0
        var longest = 0
        var last: Day?
        for day in loggedDays.filter({ $0 <= today }).sorted() {
            if let last, !freeze(from: last.adding(1), upTo: day) { run = 0 }
            run += 1
            longest = max(longest, run)
            last = day
        }
        if let last, last < today, !freeze(from: last.adding(1), upTo: today) { run = 0 }

        current = run
        self.longest = longest
        todayIsOpen = !loggedDays.contains(today)
        frozenDays = frozen
        hasFreezeThisMonth = !spentMonths.contains(today.month)
        let weekStart = today.adding(-((today.weekday - calendar.firstWeekday + 7) % 7))
        week = (0..<7).map {
            let day = weekStart.adding($0)
            return WeekDay(
                day: day, isLogged: day <= today && loggedDays.contains(day), isFrozen: frozen.contains(day), isToday: day == today)
        }
    }
}
