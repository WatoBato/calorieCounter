import Foundation
import Testing
@testable import CalorieCore

private func calendar(_ firstWeekday: Int = 2, _ identifier: Calendar.Identifier = .gregorian) -> Calendar {
    var calendar = Calendar(identifier: identifier)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    calendar.firstWeekday = firstWeekday
    return calendar
}
private func day(_ year: Int, _ month: Int, _ date: Int) -> Day {
    Day(calendar().date(from: DateComponents(year: year, month: month, day: date, hour: 12))!, calendar: calendar())
}

@Test func aMonthStartsUnderItsWeekday() {
    let may = MonthPage(day(2024, 5, 14), calendar: calendar())
    #expect((may.id, may.days.last, may.days.count) == (day(2024, 5, 1), day(2024, 5, 31), 31))
    #expect((may.blanks, may.weeks) == (2, 5))
    #expect(MonthPage(day(2024, 5, 31), calendar: calendar(1)).blanks == 3)
    let june = MonthPage(day(2024, 6, 1), calendar: calendar())
    #expect((june.blanks, june.weeks) == (5, 5))
    let february = MonthPage(day(2027, 2, 9), calendar: calendar())
    #expect((february.blanks, february.weeks, february.days.count) == (0, 4, 28))
}

@Test func monthsRunFromTheFirstDayToTheLast() {
    let pages = MonthPage.all(from: day(2023, 11, 30), through: day(2024, 3, 1), calendar: calendar())
    #expect(pages.map(\.id) == [day(2023, 11, 1), day(2023, 12, 1), day(2024, 1, 1), day(2024, 2, 1), day(2024, 3, 1)])
    #expect(pages.map(\.days.count) == [30, 31, 31, 29, 31])
    #expect(MonthPage.all(from: day(2024, 3, 1), through: day(2024, 3, 31), calendar: calendar()).count == 1)
    #expect(MonthPage.all(from: day(2024, 5, 2), through: day(2024, 3, 31), calendar: calendar()).map(\.id) == [day(2024, 3, 1)])
}

@Test func monthsFollowOtherCalendars() {
    let pages = MonthPage.all(from: day(2024, 1, 1), through: day(2024, 12, 31), calendar: calendar(7, .islamicUmmAlQura))
    #expect((12...14).contains(pages.count))
    for (month, next) in zip(pages, pages.dropFirst()) { #expect(month.days.last?.adding(1) == next.id) }
}
