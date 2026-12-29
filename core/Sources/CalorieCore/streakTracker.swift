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
    /// Missed days in the current streak, covered by the free freeze.
    public let frozenDays: Set<Day>
    public let hasFreezeThisMonth: Bool

    /// Each month has one freeze. It covers a missed day by itself, and is spent only if that saves the streak.
    /// With two missed days in a month, it goes to the later one. `longest` places the freezes afresh for each streak,
    /// so logging one more day, however old, never lowers `current` or `longest`.
    /// Days after today are left out.
    public init(loggedDays: Set<Day>, now: Date, calendar: Calendar) {
        let today = Day(now, calendar: calendar)
        let logged = loggedDays.filter { $0 <= today }

        /// Walks back from `last` to a missed day whose month has no freeze left.
        func streak(endingOn last: Day) -> (count: Int, frozen: Set<Day>) {
            var count = 0
            var frozen: Set<Day> = []
            // Missed days that only count as frozen once a logged day turns up before them.
            var waiting: [Day] = []
            var spentMonths: Set<Int> = []
            var day = last
            while true {
                if logged.contains(day) {
                    count += 1
                    frozen.formUnion(waiting)
                    waiting = []
                } else if spentMonths.insert(day.month).inserted {
                    waiting.append(day)
                } else {
                    return (count, frozen)
                }
                day = day.adding(-1)
            }
        }

        let isOpen = !logged.contains(today)
        let latest = streak(endingOn: isOpen ? today.adding(-1) : today)
        current = latest.count
        longest = logged.filter { !logged.contains($0.adding(1)) }.map { streak(endingOn: $0).count }.max() ?? 0
        todayIsOpen = isOpen
        frozenDays = latest.frozen
        hasFreezeThisMonth = !latest.frozen.contains { $0.month == today.month }
        let weekStart = today.adding(-((today.weekday - calendar.firstWeekday + 7) % 7))
        week = (0..<7).map {
            let day = weekStart.adding($0)
            return WeekDay(
                day: day, isLogged: logged.contains(day), isFrozen: latest.frozen.contains(day), isToday: day == today)
        }
    }
}
