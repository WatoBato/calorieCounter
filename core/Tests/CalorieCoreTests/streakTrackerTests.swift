import Foundation
import Testing
@testable import CalorieCore

private typealias Day = StreakTracker.Day

private func calendar(_ zone: String = "America/Los_Angeles", firstWeekday: Int = 1) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    calendar.firstWeekday = firstWeekday
    return calendar
}

private func time(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

private func day(_ date: String) -> Day { Day(time(date + "T12:00:00Z"), calendar: calendar("UTC")) }

private func days(_ dates: String...) -> Set<Day> { Set(dates.map(day)) }

/// The tracker as seen at noon UTC.
private func tracker(_ logged: Set<Day>, on date: String) -> StreakTracker {
    StreakTracker(loggedDays: logged, now: time(date + "T12:00:00Z"), calendar: calendar("UTC"))
}

@Test func noLogMeansNoStreak() {
    let empty = tracker([], on: "2026-06-10")
    #expect(empty.current == 0)
    #expect(empty.longest == 0)
    #expect(empty.todayIsOpen)
    #expect(empty.hasFreezeThisMonth)
}

@Test func streakHoldsUntilTodayEnds() {
    let logged = days("2026-06-08", "2026-06-09")
    let open = tracker(logged, on: "2026-06-10")
    #expect(open.current == 2)
    #expect(open.todayIsOpen)
    #expect(open.frozenDays.isEmpty)

    let done = tracker(logged.union(days("2026-06-10")), on: "2026-06-10")
    #expect(done.current == 3)
    #expect(!done.todayIsOpen)
}

@Test func freezeCoversOneMissedDayAMonth() {
    let once = tracker(days("2026-06-01", "2026-06-02", "2026-06-04"), on: "2026-06-04")
    #expect(once.current == 3)
    #expect(once.frozenDays == days("2026-06-03"))
    #expect(!once.hasFreezeThisMonth)

    let twice = tracker(days("2026-06-01", "2026-06-02", "2026-06-04", "2026-06-06"), on: "2026-06-06")
    // The later gap gets the freeze: 4 and 6 June. The longest streak is still 1, 2 and 4 June.
    #expect(twice.current == 2)
    #expect(twice.longest == 3)
    #expect(twice.frozenDays == days("2026-06-05"))

    let nextMonth = tracker(days("2026-06-28", "2026-06-30", "2026-07-02"), on: "2026-07-02")
    #expect(nextMonth.current == 3)
    #expect(nextMonth.frozenDays == days("2026-06-29", "2026-07-01"))
}

@Test func freezeIsNotSpentOnALostStreak() {
    let lost = tracker(days("2026-06-01", "2026-06-04"), on: "2026-06-04")
    #expect(lost.current == 1)
    #expect(lost.frozenDays.isEmpty)
    #expect(lost.hasFreezeThisMonth)
}

@Test func missedYesterdayIsFrozenWhileTodayIsOpen() {
    let logged = days("2026-06-07", "2026-06-08")
    let saved = tracker(logged, on: "2026-06-10")
    #expect(saved.current == 2)
    #expect(saved.frozenDays == days("2026-06-09"))
    #expect(tracker(logged, on: "2026-06-11").current == 0)
    #expect(tracker(logged, on: "2026-06-11").longest == 2)
}

@Test func backfillJoinsStreaksAndReturnsTheFreeze() {
    let gap = days("2026-06-05", "2026-06-06", "2026-06-09", "2026-06-10")
    #expect(tracker(gap, on: "2026-06-10").current == 2)
    let half = tracker(gap.union(days("2026-06-07")), on: "2026-06-10")
    #expect(half.current == 5)
    #expect(half.frozenDays == days("2026-06-08"))
    let full = tracker(gap.union(days("2026-06-07", "2026-06-08")), on: "2026-06-10")
    #expect(full.current == 6)
    #expect(full.hasFreezeThisMonth)
}

@Test func backfillingAnOldDayKeepsTheStreak() {
    let june = { (range: ClosedRange<Int>) in Set(range.map { day("2026-06-01").adding($0 - 1) }) }
    let before = tracker(june(5...28), on: "2026-06-30")
    #expect(before.current == 24 && before.longest == 24)
    // 3 and 5 to 28 June make 25 with the 4th frozen, but today's streak needs the freeze on the 29th.
    let after = tracker(june(5...28).union(june(3...3)), on: "2026-06-30")
    #expect(after.current == 24 && after.longest == 25)
    #expect(after.frozenDays == days("2026-06-29"))

    let gap = june(5...24).union(june(26...29))
    #expect(tracker(gap, on: "2026-06-29").current == 24)
    let filled = tracker(gap.union(june(3...3)), on: "2026-06-29")
    #expect(filled.current == 24 && filled.longest == 24)
}

@Test func loggingOneMoreDayNeverLowersAStreak() {
    // Every set of days from 26 June to 5 July, seen on 5 July, with each missing day added in turn.
    let first = day("2026-06-26")
    let streaks = (0..<1024).map { bits in
        tracker(Set((0..<10).filter { bits >> $0 & 1 == 1 }.map(first.adding)), on: "2026-07-05")
    }
    let losses = (0..<1024).flatMap { bits in
        (0..<10).filter { bits >> $0 & 1 == 0 }.filter {
            let (old, new) = (streaks[bits], streaks[bits | 1 << $0])
            return new.current < old.current || new.longest < old.longest
        }
    }
    #expect(losses.isEmpty)
    #expect(streaks.allSatisfy { $0.current <= $0.longest })
}

@Test func futureDaysDoNotCount() {
    let ahead = tracker(days("2026-06-10", "2026-06-11", "2026-06-12"), on: "2026-06-10")
    #expect(ahead.current == 1)
    #expect(ahead.longest == 1)
    #expect(ahead.week.filter(\.isLogged).map(\.day) == [day("2026-06-10")])
}

@Test func leapDayAndNewYearAreOrdinaryDays() {
    #expect(tracker(days("2028-02-28", "2028-02-29", "2028-03-01"), on: "2028-03-01").current == 3)
    #expect(tracker(days("2026-12-31", "2027-01-01"), on: "2027-01-01").frozenDays.isEmpty)
}

@Test func daylightSavingDaysCountOnce() {
    // Los Angeles springs forward on 8 March 2026 and falls back on 1 November 2026.
    let zone = calendar()
    let spring = ["2026-03-08T07:30:00Z", "2026-03-08T08:30:00Z", "2026-03-09T06:30:00Z", "2026-03-09T07:30:00Z"].map { Day(time($0), calendar: zone) }
    #expect(spring == [day("2026-03-07"), day("2026-03-08"), day("2026-03-08"), day("2026-03-09")])
    let autumn = ["2026-11-01T06:30:00Z", "2026-11-01T07:30:00Z", "2026-11-02T07:30:00Z", "2026-11-02T08:30:00Z"].map { Day(time($0), calendar: zone) }
    #expect(autumn == [day("2026-10-31"), day("2026-11-01"), day("2026-11-01"), day("2026-11-02")])
    let result = StreakTracker(loggedDays: Set(autumn), now: time("2026-11-02T20:00:00Z"), calendar: zone)
    #expect(result.current == 3)
}

@Test func travelKeepsTheDayTheUserLivedIn() {
    // 9 June, 22:00 in Los Angeles is already 10 June in Tokyo.
    let dinner = time("2026-06-10T05:00:00Z")
    #expect(Day(dinner, calendar: calendar()) == day("2026-06-09"))
    #expect(Day(dinner, calendar: calendar("Asia/Tokyo")) == day("2026-06-10"))

    // The flight over the date line skips 10 June. The freeze covers it.
    let landed = StreakTracker(
        loggedDays: days("2026-06-08", "2026-06-09", "2026-06-11"), now: time("2026-06-11T03:00:00Z"), calendar: calendar("Asia/Tokyo"))
    #expect(landed.current == 3)

    // Back in Los Angeles it is 10 June again, so the 11th waits its turn and nothing is lost.
    let home = StreakTracker(
        loggedDays: days("2026-06-08", "2026-06-09", "2026-06-10", "2026-06-11"), now: time("2026-06-11T04:00:00Z"), calendar: calendar())
    #expect(home.current == 3)
}

@Test func daysIgnoreTheUsersCalendarSystem() {
    var buddhist = Calendar(identifier: .buddhist)
    buddhist.timeZone = TimeZone(identifier: "Asia/Bangkok")!
    let lunch = time("2026-06-10T05:00:00Z")
    #expect(Day(lunch, calendar: buddhist) == day("2026-06-10"))
    #expect(buddhist.isDate(Day(lunch, calendar: buddhist).noon(in: buddhist), inSameDayAs: lunch))
}

@Test func weekStartsWhereTheCalendarSays() {
    // 10 June 2026 is a Wednesday.
    let logged = days("2026-06-07", "2026-06-08", "2026-06-10")
    let sunday = StreakTracker(loggedDays: logged, now: time("2026-06-10T12:00:00Z"), calendar: calendar("UTC"))
    #expect(sunday.week.map(\.day) == (0..<7).map { day("2026-06-07").adding($0) })
    #expect(sunday.week.map(\.isLogged) == [true, true, false, true, false, false, false])
    #expect(sunday.week.map(\.isFrozen) == [false, false, true, false, false, false, false])
    #expect(sunday.week.map(\.isToday) == [false, false, false, true, false, false, false])

    let monday = StreakTracker(loggedDays: logged, now: time("2026-06-10T12:00:00Z"), calendar: calendar("UTC", firstWeekday: 2))
    #expect(monday.week.first?.day == day("2026-06-08"))

    let onSunday = StreakTracker(loggedDays: logged, now: time("2026-06-07T12:00:00Z"), calendar: calendar("UTC", firstWeekday: 2))
    #expect(onSunday.week.first?.day == day("2026-06-01"))
    #expect(onSunday.week.last?.isToday == true)
}
