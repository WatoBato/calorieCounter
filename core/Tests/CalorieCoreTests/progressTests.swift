import Foundation
import Testing
@testable import CalorieCore

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// 8 am, `offset` days after 1 January 2026.
private func day(_ offset: Int, hour: Int = 8, in calendar: Calendar = utc) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 1, day: 1 + offset, hour: hour))!
}

private func weights(_ kgs: [(Int, Double)]) -> WeightHistory {
    WeightHistory(kgs.map { WeightEntry(date: day($0.0), kg: $0.1) }, calendar: utc)
}

private func meals(_ kcals: [(Int, Double)]) -> IntakeHistory {
    IntakeHistory(kcals.map { (day($0.0), Nutrients(kcal: $0.1, protein: 0, carbs: 0, fat: 0)) }, calendar: utc)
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
    let history = WeightHistory([
        WeightEntry(date: day(1, hour: 20), kg: 79), WeightEntry(date: day(1, hour: 7), kg: 90), WeightEntry(date: day(0), kg: 80),
    ], calendar: utc)
    #expect(history.points.map(\.kg) == [80, 79])
    #expect(isClose(history.points.last?.trendKg, 79.8))
}

@Test func changeNeedsEnoughHistory() {
    #expect(isClose(threeWeighIns.change(over: .days3, today: day(3)), -0.848))
    #expect(isClose(threeWeighIns.change(over: .allTime, today: day(3)), -0.848))
    // Days count, not hours: 1 am on day 3 is still three days after 8 am on day 0.
    #expect(isClose(threeWeighIns.change(over: .days3, today: day(3, hour: 1)), -0.848))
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
    #expect(isClose(threeWeighIns.goalShare(startKg: 80, goalKg: 70), 0.0848))
    #expect(isClose(weights([(0, 62)]).goalShare(startKg: 60, goalKg: 70), 0.2))
    #expect(weights([(0, 69)]).goalShare(startKg: 80, goalKg: 70) == 1)
    #expect(weights([(0, 81)]).goalShare(startKg: 80, goalKg: 70) == 0)
    #expect(weights([(0, 80)]).goalShare(startKg: 80, goalKg: 80) == nil)
    #expect(weights([]).goalShare(startKg: 80, goalKg: 70) == nil)
}

@Test func lineFitsByLeastSquares() throws {
    // x = -14, -7, 0 about -7; kg about 79.3333. Slope = (-7 x 0.6667 + 7 x -0.3333) / 98 = -1/14. Today = 79.3333 - 0.5.
    let line = try #require(weights([(0, 80), (7, 79), (14, 79)]).line(today: day(14)))
    #expect(isClose(line.kgPerDay, -1.0 / 14))
    #expect(isClose(line.kgToday, 78.833333, within: 1e-5))
}

@Test func goalDateFollowsTheTrend() {
    // 78 kg on day 20, so 3 kg more at 0.1 a day is 30 days on.
    #expect(steadyLoss.goalDate(goalKg: 75, today: day(20)) == utc.startOfDay(for: day(50)))
    #expect(steadyLoss.goalDate(goalKg: 82, today: day(20)) == nil)
    // 38 kg at 0.1 a day is 380 days; at 0.001 a day, 3 kg is over 8 years.
    #expect(steadyLoss.goalDate(goalKg: 40, today: day(20)) == utc.startOfDay(for: day(400)))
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

@Test func macrosStackByDay() {
    let lunch = Nutrients(kcal: 410, protein: 20, carbs: 50, fat: 6)
    let snack = Nutrients(kcal: 80, protein: 10, carbs: 0, fat: 4)
    let days = IntakeHistory([(day(0), lunch), (day(0, hour: 22), snack), (day(2), snack)], calendar: utc)
        .days(from: day(0), through: day(2))
    #expect(days.map { $0.total?.kcal } == [490, nil, 80])
    // 30 g x 4, 50 g x 4, 10 g x 9.
    #expect([days[0].proteinKcal, days[0].carbsKcal, days[0].fatKcal] == [120, 200, 90])
    #expect(days[1].proteinKcal == 0)
}

// Clocks go forward on 8 March 2026 in Los Angeles, and at midnight on 6 September 2026 in Santiago.
@Test(arguments: [("America/Los_Angeles", 60), ("America/Santiago", 241)])
func clockChangesDoNotLoseADay(zone: String, first: Int) throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: zone))
    let offsets = Array(first..<(first + 15))
    let food = Nutrients(kcal: 2000, protein: 0, carbs: 0, fat: 0)
    let intake = IntakeHistory(offsets.map { (day($0, hour: 23, in: calendar), food) }, calendar: calendar)
    let days = intake.days(from: day(first, in: calendar), through: day(first + 14, in: calendar))
    #expect(days.count == 15)
    #expect(days.allSatisfy { $0.total?.kcal == 2000 })
    let history = WeightHistory(offsets.map { WeightEntry(date: day($0, in: calendar), kg: 80) }, calendar: calendar)
    #expect(history.change(over: .days14, today: day(first + 14, in: calendar)) == 0)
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
