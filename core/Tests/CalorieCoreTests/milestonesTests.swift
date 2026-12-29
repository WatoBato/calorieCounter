import Foundation
import Testing
@testable import CalorieCore

private func reached(_ facts: MilestoneFacts) -> Set<String> {
    Set(Milestones.all(for: facts).filter(\.isReached).map(\.id))
}

private func progress(_ id: String, _ facts: MilestoneFacts) -> Double? {
    Milestones.all(for: facts).first { $0.id == id }?.progress
}

@Test func newUserHasNothingYet() {
    let all = Milestones.all(for: MilestoneFacts())
    #expect(all.count == 17)
    #expect(Set(all.map(\.id)).count == 17)
    #expect(Set(all.map(\.title)).count == 17)
    #expect(all.allSatisfy { $0.progress == 0 && !$0.title.isEmpty && !$0.detail.isEmpty })
}

@Test func streakMilestonesUseTheLongestStreak() {
    #expect(reached(MilestoneFacts(longestStreak: 14)) == ["streak3", "streak7", "streak14"])
    #expect(progress("streak30", MilestoneFacts(longestStreak: 15)) == 0.5)
    #expect(progress("streak365", MilestoneFacts(longestStreak: 400)) == 1)
}

@Test func countsReachTheirMilestones() {
    #expect(reached(MilestoneFacts(mealsLogged: 4)) == ["meals1"])
    #expect(reached(MilestoneFacts(mealsLogged: 50, mostMealsInADay: 3)) == ["meals1", "meals5", "meals50", "threeMeals"])
    #expect(reached(MilestoneFacts(daysWaterGoalMet: 1, daysOnTarget: 7, barcodesScanned: 2)) == ["waterGoal", "onTarget7", "firstBarcode"])
    #expect(progress("onTarget30", MilestoneFacts(daysOnTarget: 6)) == 0.2)
}

private func isOnTarget(kcal: Double, goal: Int, minimum: Int) throws -> Bool {
    let profile = Profile(
        sex: .female, birthDate: StreakTracker.Day(number: 0), heightCm: 165, weightKg: 65, workouts: .zeroToTwo, goal: .maintain,
        targetWeightKg: 65, paceKgPerWeek: 0.5)
    var plan = try GoalPlanner.plan(for: profile, on: Date(timeIntervalSince1970: 1_780_000_000), calendar: Calendar(identifier: .gregorian))
    plan.kcal = goal
    plan.minimumKcal = minimum
    let log = DayLog(foods: [Nutrients(kcal: kcal, protein: 0, carbs: 0, fat: 0)])
    return Milestones.isOnTarget(DayBudget(plan: plan, today: log, yesterday: nil, addsBurned: false, rollsOver: false))
}

@Test(arguments: [(2000.0, true), (1800, true), (2200, true), (1799, false), (2201, false), (600, false)])
func onTargetIsTenPercentEitherWay(kcal: Double, isOnTarget wanted: Bool) throws {
    #expect(try isOnTarget(kcal: kcal, goal: 2000, minimum: 1200) == wanted)
}

@Test func onTargetIsNeverBelowTheSafeMinimum() throws {
    #expect(try !isOnTarget(kcal: 1080, goal: 1200, minimum: 1200))
    #expect(try !isOnTarget(kcal: 1199, goal: 1200, minimum: 1200))
    #expect(try isOnTarget(kcal: 1200, goal: 1200, minimum: 1200))
    #expect(try isOnTarget(kcal: 1320, goal: 1200, minimum: 1200))
    #expect(try !isOnTarget(kcal: 1448, goal: 1608, minimum: 1569))
    #expect(try !isOnTarget(kcal: 0, goal: 0, minimum: 0))
}

@Test func weightGoalWorksBothWays() {
    #expect(progress("weightGoal", MilestoneFacts(startWeight: 80, weight: 75, goalWeight: 70)) == 0.5)
    #expect(progress("weightGoal", MilestoneFacts(startWeight: 50, weight: 57.5, goalWeight: 60)) == 0.75)
    #expect(progress("weightGoal", MilestoneFacts(startWeight: 80, weight: 82, goalWeight: 70)) == 0)
    #expect(reached(MilestoneFacts(startWeight: 80, weight: 69, goalWeight: 70)) == ["weightGoal"])
    #expect(progress("weightGoal", MilestoneFacts(startWeight: 70, weight: 70, goalWeight: 70)) == 0)
    #expect(progress("weightGoal", MilestoneFacts(weight: 70, goalWeight: 65)) == 0)
}
