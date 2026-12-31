import Foundation
import Testing
@testable import CalorieCore

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
}()
private let today = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))!

private func person(age: Int = 30, kg: Double = 80, _ goal: Profile.Goal = .lose, target: Double = 70) -> Profile {
    Profile(
        sex: .male, birthDate: Day(calendar.date(byAdding: .year, value: -age, to: today)!, calendar: calendar), heightCm: 180, weightKg: kg,
        workouts: .threeToFive, goal: goal, targetWeightKg: target, paceKgPerWeek: 2)
}
private func plan(_ profile: Profile) throws -> GoalPlan { try GoalPlanner.plan(for: profile, on: today, calendar: calendar) }

@Test func caloriesByHandMoveTheMacrosAndTheDate() throws {
    let profile = person()
    let ours = try plan(profile)
    let more = ours.changed(toKcal: ours.kcal + 300, for: profile, on: today, calendar: calendar)
    #expect(more.kcal == ours.kcal + 300)
    #expect(abs(4 * more.protein + 4 * more.carbs + 9 * more.fat - more.kcal) <= 12)
    #expect(try #require(more.goalDate) > #require(ours.goalDate))
    #expect(more.weeklyChangeKg > ours.weeklyChangeKg && more.weeklyChangeKg < 0)
    #expect(ours.notes != [] && more.notes == [])
    #expect(ours.changed(toKcal: ours.kcal, for: profile, on: today, calendar: calendar) == ours)
}

@Test func caloriesByHandCanGoUnderOurSuggestion() throws {
    let profile = person()
    let ours = try plan(profile)
    let low = ours.changed(toKcal: 1000, for: profile, on: today, calendar: calendar)
    #expect(low.kcal == 1000 && low.kcal < ours.minimumKcal)
    // Typed by mistake, it still leaves macros to scale back up from.
    #expect(ours.changed(toKcal: 0, for: profile, on: today, calendar: calendar).protein > 0)
}

@Test func noGoalDateWhenTheCaloriesDoNotLeadThere() throws {
    let profile = person()
    let ours = try plan(profile)
    for kcal in [ours.maintenanceKcal, ours.maintenanceKcal - 1, ours.maintenanceKcal + 400] {
        #expect(ours.changed(toKcal: kcal, for: profile, on: today, calendar: calendar).goalDate == nil)
    }
    let steady = person(.maintain)
    #expect(try plan(steady).changed(toKcal: 1900, for: steady, on: today, calendar: calendar).goalDate == nil)
}

@Test(arguments: [person(age: 15, kg: 60), person(kg: 55, .maintain)])
func nobodyAtRiskCanSetALossByHand(profile: Profile) throws {
    let ours = try plan(profile)
    #expect(ours.leastKcal >= ours.maintenanceKcal)
    let edited = ours.changed(toKcal: 1200, for: profile, on: today, calendar: calendar)
    #expect(edited.kcal == ours.leastKcal && edited.weeklyChangeKg >= 0)
    let more = ours.changed(toKcal: ours.kcal + 200, for: profile, on: today, calendar: calendar)
    #expect(more.leastKcal == ours.leastKcal)
}

@Test func adviceLeavesOutTheCapOnProtein() throws {
    var ours = try plan(person())
    ours.notes = [.proteinCapped(grams: 120), .ketoCare]
    #expect(ours.advice == [PlanNote.ketoCare.text])
}
