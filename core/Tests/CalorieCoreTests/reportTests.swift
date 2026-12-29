import Foundation
import Testing
@testable import CalorieCore

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    return calendar
}()
private let noon = calendar.date(from: DateComponents(year: 2024, month: 5, day: 14, hour: 12, minute: 5))!
private let today = Day(noon, calendar: calendar)

private func date(_ back: Int) -> Date { calendar.date(byAdding: .day, value: -back, to: noon)! }
private func meal(_ kcal: Double, daysAgo back: Int, fiber: Double? = 10, title: String = "Soup") -> LoggedMeal {
    let food = MealAnalysis(name: title, grams: 100, per100: Nutrients(kcal: kcal, protein: 50, carbs: 100, fat: 20, fiber: fiber), source: .user)
    return LoggedMeal(date: date(back), calendar: calendar, origin: .search, meal: food)
}
private func planned(_ kcal: Int, from back: Int) -> Diary {
    let profile = Profile(
        sex: .female, birthDate: Day(number: 7000), heightCm: 168, weightKg: 66, workouts: .threeToFive, goal: .maintain, targetWeightKg: 66,
        paceKgPerWeek: 0)
    var plan = try! GoalPlanner.plan(for: profile, on: noon, calendar: calendar)
    plan.kcal = kcal
    plan.waterMl = 2000
    var diary = Diary()
    diary.setPlan(plan, profile: profile, today: today.adding(-back))
    return diary
}

@Test func aReportAveragesFinishedDaysWithFood() {
    var diary = planned(2000, from: 10)
    diary.log(meal(9000, daysAgo: 8))
    diary.log(meal(2000, daysAgo: 7))
    diary.log(meal(1000, daysAgo: 1, fiber: nil))
    diary.log(meal(300, daysAgo: 0))
    diary.log(Water(date: date(3), ml: 1500, calendar: calendar))
    diary.log(WeightEntry(date: date(9), kg: 67, calendar: calendar))
    diary.log(WeightEntry(date: date(2), kg: 66, calendar: calendar))
    let report = DiaryReport(diary, days: 7, today: today, calendar: calendar)
    #expect(report.first == today.adding(-7) && report.last == today.adding(-1))
    #expect(report.eaten?.kcal == 1500)
    #expect(report.goal?.kcal == 2000)
    #expect(report.eaten?.partial == [.fiber])
    #expect(report.daysLogged == 2 && report.daysOnGoal == 1)
    #expect(report.waterMl == 1500 && report.waterGoalMl == 2000)
    #expect(report.weights.map(\.kg) == [66])
    #expect(report.rows.map { today.number - $0.day.number } == [7, 3, 2, 1])
    #expect(report.rows[1].eaten == nil && report.rows[2].kg == 66)
}

@Test func aReportUsesTheGoalOfEachDay() {
    var diary = planned(2000, from: 10)
    diary.log(meal(2000, daysAgo: 5))
    var later = diary.about.plan!
    later.kcal = 2400
    diary.setPlan(later, profile: nil, today: today.adding(-3))
    diary.log(meal(2000, daysAgo: 2))
    #expect(DiaryReport(diary, days: 7, today: today, calendar: calendar).goal?.kcal == 2200)
}

@Test func anEmptyReportHasNoAverages() {
    let report = DiaryReport(Diary(), days: 30, today: today, calendar: calendar)
    #expect(report.eaten == nil && report.goal == nil && report.waterMl == nil && report.rows.isEmpty)
}

@Test func theTableHoldsEverythingAsEaten() {
    var diary = Diary()
    var soup = meal(200, daysAgo: 0, title: "Mum's \"hot\", red\nsoup")
    soup.meal.shareEaten = 0.5
    diary.log(soup)
    diary.log(Water(date: date(0), ml: 250, calendar: calendar))
    diary.log(Exercise(date: date(0), name: "Run", minutes: 32, met: 9, kcal: 310), on: today)
    diary.setSteps(7420, on: today)
    diary.log(WeightEntry(date: date(1), kg: 74.6, calendar: calendar))
    let lines = diary.csv(calendar: calendar).components(separatedBy: "\r\n")
    let name = "\"Mum's \"\"hot\"\", red\nsoup\""
    #expect(lines[1] == "2024-05-14,12:05,Food,\(name),\(name),50.0,g,100.0,25.0,50.0,10.0,5.0,,,,,,,,,")
    #expect(lines[2].hasPrefix("2024-05-14,12:05,Water,\"\",\"\",250.0,ml,,"))
    #expect(lines[3].hasPrefix("2024-05-14,12:05,Exercise,\"\",\"Run\",32.0,min,310.0,,"))
    #expect(lines[4].hasPrefix("2024-05-14,,Steps,\"\",\"\",7420.0,steps,"))
    #expect(lines[5].hasPrefix("2024-05-13,12:05,Weight,\"\",\"\",74.6,kg,"))
    #expect(lines.count == 7 && lines[6].isEmpty)
    let columns = lines[0].filter { $0 == "," }.count
    #expect(lines[2...5].allSatisfy { $0.filter { $0 == "," }.count == columns })
}

@Test func theJsonHoldsDaysAndSettings() throws {
    var diary = planned(2000, from: 1)
    diary.log(meal(200, daysAgo: 0))
    let json = try #require(try JSONSerialization.jsonObject(with: diary.json()) as? [String: Any])
    let days = try #require(json["days"] as? [[String: Any]])
    #expect(days.count == 1 && days[0]["date"] as? String == "2024-05-14")
    let about = try #require(json["about"] as? [String: Any])
    #expect((about["plan"] as? [String: Any])?["kcal"] as? Int == 2000)
}
