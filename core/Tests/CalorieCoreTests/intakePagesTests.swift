import Foundation
import Testing
@testable import CalorieCore

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    return calendar
}()
private let noon = calendar.date(from: DateComponents(year: 2027, month: 1, day: 13, hour: 12))!
private let today = Day(noon, calendar: calendar)

private func diary(_ kcal: [Int: Double], goal: Int = 2000) -> Diary {
    var diary = Diary()
    var plan = try! GoalPlanner.plan(
        for: Profile(
            sex: .female, birthDate: Day(number: 7000), heightCm: 168, weightKg: 66, workouts: .zeroToTwo, goal: .maintain, targetWeightKg: 66,
            paceKgPerWeek: 0),
        on: noon, calendar: calendar)
    plan.kcal = goal
    diary.setPlan(plan, profile: nil, today: today.adding(-400))
    for (back, kcal) in kcal {
        let meal = MealAnalysis(name: "Soup", grams: 100, per100: Nutrients(kcal: kcal, protein: kcal / 20, carbs: 10, fat: 5), source: .user)
        diary.log(LoggedMeal(date: calendar.date(byAdding: .day, value: -back, to: noon)!, calendar: calendar, origin: .search, meal: meal))
    }
    return diary
}
private func pages(_ diary: Diary, span: Int = 7) -> IntakePages { IntakePages(diary, span: span, today: today, calendar: calendar) }

@Test func averagesLeaveOutTodayAndDaysWithNoFood() throws {
    let page = try #require(pages(diary([0: 400, 1: 1900, 3: 2100, 4: 1300])).pages.last)
    #expect((page.first, page.last) == (today.adding(-6), today))
    #expect((page.logged, page.finished, page.onGoal) == (4, 3, 2))
    let average = try #require(page.average)
    #expect(abs(average.kcal - 5300 / 3) < 0.001)
    #expect(abs(average.protein - 265 / 3) < 0.001)
    #expect(page.goalKcal == 2000)
}

@Test func pagesAreWholeWeeksThatEndToday() {
    #expect(pages(diary([6: 2000])).pages.count == 1)
    let weeks = pages(diary([7: 2000]))
    #expect(weeks.pages.map(\.last) == [today.adding(-7), today])
    #expect(weeks.bars.count == 14 && weeks.bars.last?.day == today && weeks.bars.map(\.kcal).filter { $0 > 0 } == [2000])
    #expect(weeks.pages.last?.average == nil)
    let months = pages(diary([40: 2000]), span: 35)
    #expect(months.bars.count == 42 && months.pages.map(\.first) == [today.adding(-41), today.adding(-34)])
    #expect(pages(diary([2: 2000]), span: 35).bars.count == 35)
    #expect(pages(diary([:])).pages.isEmpty)
}

@Test func aPageKeepsTheGoalItsDaysHad() {
    var diary = diary([10: 1500, 1: 2400], goal: 1500)
    var plan = diary.about.plan!
    plan.kcal = 2400
    diary.setPlan(plan, profile: nil, today: today.adding(-2))
    let weeks = pages(diary)
    #expect(weeks.pages.map(\.goalKcal) == [1500, 2400])
    #expect(weeks.pages.map(\.onGoal) == [1, 1])
}

@Test func oneHugeDayDoesNotFlattenTheChart() {
    #expect(pages(diary([1: 1200])).highestKcal == 2000)
    #expect(pages(diary([1: 2600])).highestKcal == 2600)
    #expect(pages(diary([1: 26000])).highestKcal == 4000)
}

@Test func aBarIsSplitByMacrosAndStillAddsUp() throws {
    // 2000 kcal, of which the macros give 4 x 100 + 4 x 10 + 9 x 5 = 485.
    let bar = try #require(pages(diary([1: 2000])).bars.dropLast().last)
    #expect(abs(bar.proteinKcal + bar.carbsKcal + bar.fatKcal - 2000) < 0.001)
    #expect(abs(bar.proteinKcal - 2000 * 400 / 485) < 0.001 && abs(bar.fatKcal - 2000 * 45 / 485) < 0.001)
    let empty = try #require(pages(diary([1: 2000])).bars.last)
    #expect(empty.kcal == 0 && empty.proteinKcal == 0)
}
