import Foundation
import Testing
@testable import CalorieCore

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// `offset` days after 1 January 2026.
private func day(_ offset: Int) -> StreakTracker.Day { StreakTracker.Day(number: 20_454 + offset) }

/// 8 am on that day.
private func time(_ offset: Int, hour: Int = 8, in calendar: Calendar = utc) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 1, day: 1 + offset, hour: hour))!
}

private func weighIn(_ offset: Int, _ kg: Double, hour: Int = 8, in calendar: Calendar = utc) -> WeightEntry {
    WeightEntry(date: time(offset, hour: hour, in: calendar), kg: kg, calendar: calendar)
}

private func weights(_ kgs: [(Int, Double)]) -> WeightHistory { WeightHistory(kgs.map { weighIn($0.0, $0.1) }) }

private func meals(_ kcals: [(Int, Double)]) -> IntakeHistory {
    IntakeHistory(kcals.map { (day($0.0), Nutrients(kcal: $0.1, protein: 0, carbs: 0, fat: 0)) })
}

private func isClose(_ value: Double?, _ want: Double, within gap: Double = 1e-6) -> Bool {
    value.map { abs($0 - want) < gap } ?? false
}

/// 80 kg on day 0, down 0.1 kg a day.
private let steadyLoss = weights((0...20).map { ($0, 80 - 0.1 * Double($0)) })

// 80; then 80 + 0.2 x -1 = 79.8; then two days on, 1 - 0.8 x 0.8 = 0.36, so 79.8 + 0.36 x -1.8 = 79.152.
private let threeWeighIns = weights([(3, 78), (0, 80), (1, 79)])

@Test func trendIsSmoothed() {
    #expect(threeWeighIns.points.map(\.kg) == [80, 79, 78])
    #expect(zip(threeWeighIns.points, [80, 79.8, 79.152]).allSatisfy { isClose($0.trendKg, $1) })
}

@Test func lastWeighInOfADayWins() {
    let history = WeightHistory([weighIn(1, 79, hour: 20), weighIn(1, 90, hour: 7), weighIn(0, 80)])
    #expect(history.points.map(\.kg) == [80, 79])
    #expect(isClose(history.points.last?.trendKg, 79.8))
}

@Test func changeNeedsEnoughHistory() {
    #expect(isClose(threeWeighIns.change(over: .days3, today: day(3)), -0.848))
    #expect(isClose(threeWeighIns.change(over: .allTime, today: day(3)), -0.848))
    for window in [WeightHistory.Window.days7, .days14, .days30, .days90] {
        #expect(threeWeighIns.change(over: window, today: day(3)) == nil)
    }
    #expect(weights([(0, 80)]).change(over: .allTime, today: day(0)) == nil)
    #expect(weights([]).change(over: .days3, today: day(0)) == nil)
}

@Test func changeFillsGapsAndSpotsOldData() {
    // 1 - 0.8^4 = 0.5904, so the trend is 80 - 5.904 = 74.096 on day 4, and halfway, 77.048, on day 2.
    let history = weights([(0, 80), (4, 70)])
    #expect(isClose(history.change(over: .days3, today: day(5)), -2.952))
    #expect(history.change(over: .days3, today: day(8)) == nil)
}

@Test func goalShareWorksBothWays() {
    #expect(isClose(threeWeighIns.goalShare(startKg: 80, goalKg: 70, today: day(3)), 0.0848))
    #expect(isClose(weights([(0, 62)]).goalShare(startKg: 60, goalKg: 70, today: day(3)), 0.2))
    #expect(weights([(0, 69)]).goalShare(startKg: 80, goalKg: 70, today: day(3)) == 1)
    #expect(weights([(0, 81)]).goalShare(startKg: 80, goalKg: 70, today: day(3)) == 0)
    #expect(weights([(0, 80)]).goalShare(startKg: 80, goalKg: 80, today: day(3)) == nil)
    #expect(weights([]).goalShare(startKg: 80, goalKg: 70, today: day(3)) == nil)
}

@Test func goalShareLeavesOutLaterWeighIns() {
    let history = weights([(0, 80), (5, 70)])
    #expect(history.goalShare(startKg: 80, goalKg: 70, today: day(0)) == 0)
    // 1 - 0.8^5 = 0.67232 of the way.
    #expect(isClose(history.goalShare(startKg: 80, goalKg: 70, today: day(5)), 0.67232))
}

@Test func lineFitsByLeastSquares() throws {
    // x = -14, -7, 0 about -7; kg about 79.3333. Slope = (-7 x 0.6667 + 7 x -0.3333) / 98 = -1/14. Today = 79.3333 - 0.5.
    let line = try #require(weights([(0, 80), (7, 79), (14, 79)]).line(today: day(14)))
    #expect(isClose(line.kgPerDay, -1.0 / 14))
    #expect(isClose(line.kgToday, 78.833333, within: 1e-5))
}

@Test func goalDateFollowsTheTrend() {
    // 78 kg on day 20, so 3 kg more at 0.1 a day is 30 days on.
    #expect(steadyLoss.goalDate(goalKg: 75, today: day(20)) == day(50))
    #expect(steadyLoss.goalDate(goalKg: 82, today: day(20)) == nil)
    // 38 kg at 0.1 a day is 380 days; at 0.001 a day, 3 kg is over 8 years.
    #expect(steadyLoss.goalDate(goalKg: 40, today: day(20)) == day(400))
    #expect(weights((0...20).map { ($0, 80 - 0.001 * Double($0)) }).goalDate(goalKg: 77, today: day(20)) == nil)
    #expect(weights((0...20).map { ($0, 80) }).goalDate(goalKg: 75, today: day(20)) == nil)
    #expect(weights((0...13).map { ($0, 80 - 0.1 * Double($0)) }).goalDate(goalKg: 75, today: day(13)) == nil)
}

@Test func bodyMassIndexAndBands() {
    // 80 / 1.8^2 = 24.691
    let index = BodyMassIndex(kg: 80, cm: 180)
    #expect(isClose(index.value, 24.691358))
    #expect(index.band == .healthy)
    // At 1 m tall the index is the weight.
    let bands: [(Double, BodyMassIndex.Band)] = [
        (18.4, .underweight), (18.5, .healthy), (24.9, .healthy), (25, .overweight), (29.9, .overweight), (30, .obese),
    ]
    for (kg, band) in bands { #expect(BodyMassIndex(kg: kg, cm: 100).band == band) }
}

@Test func averageSkipsEmptyDays() {
    let history = meals([(0, 500), (0, 700), (2, 1800), (9, 4000)])
    #expect(history.averageKcal(from: day(0), through: day(2)) == 1500)
    #expect(history.averageKcal(from: day(3), through: day(8)) == nil)
    #expect(history.averageKcal(from: day(2), through: day(0)) == nil)
}

@Test func waterAndBlackCoffeeAreNotADayOfFood() throws {
    let foods = FoodDatabase.bundled
    let water = try #require(foods.food(id: 173647)).per100.scaled(by: 2.5)
    let coffee = try #require(foods.food(id: 171890)).per100.scaled(by: 2.4)
    let meal = Nutrients(kcal: 2200, protein: 0, carbs: 0, fat: 0)
    let intake = IntakeHistory((0..<28).flatMap { offset in
        offset.isMultiple(of: 2) ? [(day(offset), meal)] : [(day(offset), water), (day(offset), coffee)]
    })
    #expect(intake.averageKcal(from: day(0), through: day(27)) == 2200)
    #expect(isClose(intake.measuredExpenditure(weights: weights((0...28).map { ($0, 70) }), today: day(28)), 2200))
    // Still shown: about 2.4 kcal of coffee.
    #expect(intake.days(from: day(1), through: day(1)).first?.total?.kcal ?? 0 > 0)
}

@Test func macrosStackByDay() {
    let lunch = Nutrients(kcal: 410, protein: 20, carbs: 50, fat: 6)
    let snack = Nutrients(kcal: 80, protein: 10, carbs: 0, fat: 4)
    let days = IntakeHistory([(day(0), lunch), (day(0), snack), (day(2), snack)])
        .days(from: day(0), through: day(2))
    #expect(days.map { $0.total?.kcal } == [490, nil, 80])
    // 30 g x 4, 50 g x 4, 10 g x 9.
    #expect([days[0].proteinKcal, days[0].carbsKcal, days[0].fatKcal] == [120, 200, 90])
    #expect(days[1].proteinKcal == 0)
}

// Clocks go forward on 8 March 2026 in Los Angeles, and at midnight on 6 September in Santiago and 24 April in Cairo, so
// those days start at 1 am. Each run is tried with the change inside it and on its first day.
@Test(arguments: [
    ("America/Los_Angeles", 60), ("America/Los_Angeles", 66), ("America/Santiago", 241), ("America/Santiago", 248), ("Africa/Cairo", 113),
])
func clockChangesDoNotLoseADay(zone: String, first: Int) throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: zone))
    let offsets = Array(first...(first + 14))
    let food = Nutrients(kcal: 2000, protein: 0, carbs: 0, fat: 0)
    let intake = IntakeHistory(offsets.map { (StreakTracker.Day(time($0, hour: 23, in: calendar), calendar: calendar), food) })
    let days = intake.days(from: day(first), through: day(first + 14))
    #expect(days.count == 15)
    #expect(days.allSatisfy { $0.total?.kcal == 2000 })
    let history = WeightHistory(offsets.map { weighIn($0, 80, in: calendar) })
    #expect(history.points.map(\.day) == offsets.map(day))
    #expect(history.change(over: .days14, today: day(first + 14)) == 0)
    #expect(isClose(intake.measuredExpenditure(weights: history, today: day(first + 14)), 2000))
    // One day on, 80 + 0.2 x -5 = 79.
    let drop = WeightHistory([weighIn(first, 80, in: calendar), weighIn(first + 1, 75, in: calendar)])
    #expect(isClose(drop.points.last?.trendKg, 79))
}

@Test func travelLeavesWeighInsOnTheirDay() throws {
    var losAngeles = utc, tokyo = utc
    losAngeles.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
    // 7 pm on day 5 in Los Angeles is noon on day 6 in Tokyo.
    let evening = weighIn(5, 80, hour: 19, in: losAngeles)
    let saved = try JSONDecoder().decode(WeightEntry.self, from: JSONEncoder().encode(evening))
    #expect(StreakTracker.Day(saved.date, calendar: tokyo) == day(6))
    #expect(saved.day == day(5))
    // Flying the other way, a weigh-in on day 5 can come after one on day 6. The line still runs by day.
    let history = WeightHistory([weighIn(6, 70, in: tokyo), evening])
    #expect(history.points.map(\.day) == [day(5), day(6)])
    #expect(isClose(history.points.last?.trendKg, 78))
}

@Test func expenditureComesFromFoodAndWeight() {
    // Losing 0.1 kg a day on 2000 kcal: 2000 + 0.1 x 7700 = 2770. The half-logged last day is left out.
    let intake = meals((0..<20).map { ($0, 2000) } + [(20, 300)])
    #expect(isClose(intake.measuredExpenditure(weights: steadyLoss, today: day(20)), 2770))
    // Gaining 0.05 kg a day on 3000 kcal: 3000 - 385 = 2615.
    let gain = weights((0...20).map { ($0, 70 + 0.05 * Double($0)) })
    #expect(isClose(meals((0..<20).map { ($0, 3000) }).measuredExpenditure(weights: gain, today: day(20)), 2615))
}

@Test func expenditureUsesOnlyTheLastFourWeeks() {
    let intake = meals((0..<20).map { ($0, 5000) } + (20..<48).map { ($0, 2000) })
    let history = weights((0..<20).map { ($0, 90) } + (20...48).map { ($0, 80 - 0.1 * Double($0 - 20)) })
    #expect(isClose(intake.measuredExpenditure(weights: history, today: day(48)), 2770))
}

@Test func expenditureNeedsFourteenDays() {
    let short = weights((0...13).map { ($0, 80) })
    #expect(meals((0...13).map { ($0, 2000) }).measuredExpenditure(weights: short, today: day(13)) == nil)
    #expect(meals((0..<13).map { ($0, 2000) }).measuredExpenditure(weights: steadyLoss, today: day(20)) == nil)
    #expect(isClose(meals((0..<14).map { ($0, 2000) }).measuredExpenditure(weights: steadyLoss, today: day(20)), 2770))
    #expect(meals([]).measuredExpenditure(weights: weights([]), today: day(20)) == nil)
}

@Test func expenditureSurvivesDailySwings() throws {
    // Same 2770, with the scale half a kilo high and low on alternate days.
    let history = weights((0...28).map { ($0, 80 - 0.1 * Double($0) + ($0.isMultiple(of: 2) ? 0.5 : -0.5)) })
    let intake = meals((0..<28).map { ($0, $0.isMultiple(of: 7) ? 3200 : 1800) })
    #expect(isClose(intake.measuredExpenditure(weights: history, today: day(28)), 2770, within: 50))
}

@Test func expenditureNeedsEnoughWeighIns() {
    // Weekly from 80 kg, down 0.1 kg a day. Three span 14 days, but one glass of water could swing them.
    let intake = meals((0..<28).map { ($0, 2000) })
    let weekly = { (count: Int) in weights((0..<count).map { ($0 * 7, 80 - 0.7 * Double($0)) }) }
    #expect(intake.measuredExpenditure(weights: weekly(3), today: day(28)) == nil)
    #expect(isClose(intake.measuredExpenditure(weights: weekly(4), today: day(28)), 2770))
    #expect(intake.measuredExpenditure(weights: weights([(0, 70), (14, 73)]), today: day(14)) == nil)
}

@Test func unlikelyExpenditureIsNotShown() {
    // Up 3 kg in 14 days on 1600 kcal: 1600 - 3 / 14 x 7700 = -50.
    let bloated = weights((0...14).map { ($0, 70 + 3 * Double($0) / 14) })
    #expect(meals((0..<14).map { ($0, 1600) }).measuredExpenditure(weights: bloated, today: day(14)) == nil)
    // 7 kg typed for 70: 14127.5 kcal a day.
    let typo = weights((0...13).map { ($0, 70) } + [(14, 7)])
    #expect(meals((0..<14).map { ($0, 2000) }).measuredExpenditure(weights: typo, today: day(14)) == nil)
}
