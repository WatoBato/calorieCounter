import Foundation

/// One month for a calendar on screen, in rows of seven that start on the calendar's first weekday.
public struct MonthPage: Equatable, Identifiable, Sendable {
    public let days: [Day]
    /// Empty places before the first day.
    public let blanks: Int

    public var id: Day { days[0] }
    public var weeks: Int { (blanks + days.count + 6) / 7 }

    /// The month that holds this day.
    public init(_ day: Day, calendar: Calendar) {
        let noon = day.noon(in: calendar)
        let first = day.adding(1 - calendar.component(.day, from: noon))
        days = (0..<calendar.range(of: .day, in: .month, for: noon)!.count).map { first.adding($0) }
        blanks = (calendar.component(.weekday, from: first.noon(in: calendar)) - calendar.firstWeekday + 7) % 7
    }

    /// Every month from one day to another, oldest first. Always holds the last one.
    public static func all(from first: Day, through last: Day, calendar: Calendar) -> [MonthPage] {
        var pages = [MonthPage(last, calendar: calendar)]
        while pages[0].id > first { pages.insert(MonthPage(pages[0].id.adding(-1), calendar: calendar), at: 0) }
        return pages
    }
}
