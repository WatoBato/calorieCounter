import Foundation
import Testing
@testable import CalorieCore

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day))!
}

private let today = day(2026, 1, 1)

private func birthday(_ year: Int, _ month: Int, _ date: Int) -> StreakTracker.Day {
    StreakTracker.Day(day(year, month, date), calendar: calendar)
}

private func zone(_ name: String, _ identifier: Calendar.Identifier = .gregorian) -> Calendar {
    var calendar = Calendar(identifier: identifier)
    calendar.timeZone = TimeZone(identifier: name)!
    return calendar
}

private func person(
    _ sex: Profile.Sex, age: Int, cm: Double, kg: Double, _ workouts: Profile.Workouts = .zeroToTwo,
    _ goal: Profile.Goal = .maintain, target: Double = 0, pace: Double = 0, _ diet: Profile.Diet = .balanced
) -> Profile {
    Profile(
        sex: sex, birthDate: birthday(2026 - age, 1, 1), heightCm: cm, weightKg: kg, workouts: workouts, goal: goal,
        targetWeightKg: target, paceKgPerWeek: pace, diet: diet)
}

private func plan(_ profile: Profile) throws -> GoalPlan {
    try GoalPlanner.plan(for: profile, on: today, calendar: calendar)
}

/// Protein, fat, carbs.
private func grams(_ plan: GoalPlan) -> [Int] { [plan.protein, plan.fat, plan.carbs] }

/// 0.3 kg a week = 0.3 x 7700 / 7 = 330 kcal a day. This person needs no clamp.
private let steadyLoss = person(.female, age: 30, cm: 165, kg: 70, .threeToFive, .lose, target: 62, pace: 0.3)
/// At a healthy weight at 17 too: 60 / 1.65^2 = 22.0.
private let slim = person(.female, age: 30, cm: 165, kg: 60, .threeToFive, .lose, target: 55, pace: 0.3)

// MARK: Energy

@Test func womanLosingSlowly() throws {
    let plan = try plan(steadyLoss)
    // Rest: 10x70 + 6.25x165 - 5x30 - 161 = 700 + 1031.25 - 150 - 161 = 1420.25
    #expect(plan.restingKcal == 1420)
    // x 1.55 = 2201.39
    #expect(plan.maintenanceKcal == 2201)
    // 2201.39 - 330 = 1871.39, rounded up
    #expect(plan.kcal == 1872)
    // 1420.25 x (1.55 - 1.375) = 248.5
    #expect(plan.exerciseKcal == 249)
    // More than the 1420.25 + 248.54 = 1668.79 of the body, and 2201.39 - 250 leaves room for it
    #expect(plan.minimumKcal == 1800)
    // 70 / 1.65^2 = 70 / 2.7225 = 25.71
    #expect(abs(plan.bmi - 25.71) < 0.005)
    // (1872 - 2201.39) / 1100 = -0.29944
    #expect(abs(plan.weeklyChangeKg + 0.29944) < 0.0001)
    // 8 kg / 0.29944 x 7 = 187.02, so 188 days: 30 more in January, 28, 31, 30, 31, 30, then 8 in July
    #expect(plan.goalDate == day(2026, 7, 8))
    #expect(plan.notes.isEmpty)
}

@Test func womanLosingSlowlyMacros() throws {
    let plan = try plan(steadyLoss)
    // Weight at BMI 25 = 25 x 2.7225 = 68.06 kg. x 1.6 = 108.9
    #expect(plan.protein == 109)
    // 0.30 x 1872 / 9 = 62.4
    #expect(plan.fat == 62)
    // (1872 - 436 - 558) / 4 = 219.5
    #expect(plan.carbs == 220)
    // 14 x 1.872 = 26.2
    #expect(plan.fiber == 26)
    // 45 x 1.872 = 84.2
    #expect(plan.sugarLimit == 84)
    #expect(plan.sodiumLimit == 2300)
}

@Test func manHoldingWeight() throws {
    let plan = try plan(person(.male, age: 40, cm: 180, kg: 80))
    // 800 + 1125 - 200 + 5 = 1730. x 1.375 = 2378.75
    #expect(plan.restingKcal == 1730)
    #expect(plan.kcal == 2379)
    #expect(plan.exerciseKcal == 0)
    // 1.2 x 80 = 96. 0.30 x 2379 / 9 = 79.3. (2379 - 384 - 711) / 4 = 321
    #expect(grams(plan) == [96, 79, 321])
    #expect(plan.weeklyChangeKg == 0)
    #expect(plan.goalDate == nil)
}

@Test func unspecifiedSexIsTheMean() throws {
    // Male 1730, female 800 + 1125 - 200 - 161 = 1564. Mean 1647.
    let plan = try plan(person(.unspecified, age: 40, cm: 180, kg: 80))
    #expect(plan.restingKcal == 1647)
}

@Test func gainStopsAtFiveHundredExtra() throws {
    let plan = try plan(person(.male, age: 25, cm: 180, kg: 65, .threeToFive, .gain, target: 72, pace: 1))
    // 650 + 1125 - 125 + 5 = 1655. x 1.55 = 2565.25. + 500 = 3065.25, rounded down
    #expect(plan.kcal == 3065)
    // 500 x 7 / 7700 = 0.4545
    #expect(plan.notes == [.gainSlowed(kgPerWeek: 500.0 * 7 / 7700)])
    // (3065 - 2565.25) / 1100 = 0.45432. 7 kg / 0.45432 x 7 = 107.9, so 108 days: 30, 28, 31, then 19 in April
    #expect(plan.goalDate == day(2026, 4, 19))
}

// MARK: Safety

@Test func lossNeverPassesOneKilo() throws {
    // 1% of 210 kg is 2.1 kg, so the 1 kg cap applies.
    // 2100 + 1250 - 125 + 5 = 3230. x 1.375 = 4441.25. - 1100 = 3341.25
    let plan = try plan(person(.male, age: 25, cm: 200, kg: 210, .zeroToTwo, .lose, target: 170, pace: 1.5))
    #expect(plan.kcal == 3342)
    #expect(plan.notes == [.lossSlowed(kgPerWeek: 1)])
}

@Test func weSuggestNoLessThanEighteenHundred() throws {
    // 1420.25 x 1.55 = 2201.39. - 0.5 x 1100 = 1651.39
    let plan = try plan(person(.female, age: 30, cm: 165, kg: 70, .threeToFive, .lose, target: 62, pace: 0.5))
    #expect(plan.kcal == 1800)
    #expect(plan.notes == [.raisedToMinimum(kcal: 1800)])
}

@Test func whoBurnsLittleStillGetsAPlanThatLosesWeight() throws {
    // 700 + 1000 - 275 - 161 = 1264. x 1.375 = 1738, so 1800 would add weight. - 250 = 1488
    let plan = try plan(person(.female, age: 55, cm: 160, kg: 70, .zeroToTwo, .lose, target: 60, pace: 0.7))
    #expect(plan.kcal == 1488)
    #expect(plan.notes == [.raisedToMinimum(kcal: 1488)])
    #expect(plan.weeklyChangeKg < 0)
}

@Test func neverUnderTwelveHundred() throws {
    // 550 + 968.75 - 325 - 161 = 1032.75, x 1.375 = 1420.03, - 550 = 870.
    let plan = try plan(person(.female, age: 65, cm: 155, kg: 55, .zeroToTwo, .lose, target: 50, pace: 0.5))
    #expect(plan.kcal == 1200)
    #expect(plan.minimumKcal == 1200)
    #expect(plan.notes == [.raisedToMinimum(kcal: 1200)])
}

@Test func clampedPlanTellsTheSlowerDate() throws {
    // (1200 - 1420.03) / 1100 = -0.20003 kg a week. 5 / 0.20003 x 7 = 174.98, so 175 days: 30, 28, 31, 30, 31, then 25 in June
    let plan = try plan(person(.female, age: 65, cm: 155, kg: 55, .zeroToTwo, .lose, target: 50, pace: 0.5))
    #expect(plan.goalDate == day(2026, 6, 25))
}

@Test func menNeverUnderFifteenHundred() throws {
    // 620 + 1031.25 - 375 + 5 = 1281.25. x 1.375 = 1761.72. - 550 = 1211.7
    let plan = try plan(person(.male, age: 75, cm: 165, kg: 62, .zeroToTwo, .lose, target: 58, pace: 0.5))
    // 1761.72 - 250 = 1511.72, rounded up
    #expect(plan.kcal == 1512)
    #expect(plan.notes == [.raisedToMinimum(kcal: 1512)])
}

@Test func workoutsAreAddedToTheFloor() throws {
    // 1000 + 968.75 - 300 - 161 = 1507.75. Workouts: x (1.725 - 1.375) = 527.7. Sum 2035.46.
    // x 1.725 = 2600.9, and - 1000 of loss would leave 1500.9.
    let heavy = try plan(person(.female, age: 60, cm: 155, kg: 100, .sixOrMore, .lose, target: 80, pace: 1))
    #expect(heavy.kcal == 2036)
    #expect(heavy.minimumKcal == 2036)
    #expect(heavy.notes == [.raisedToRestingBurn(kcal: 2036)])
    // 750 + 1031.25 - 200 - 161 = 1420.25. x 1.35 = 1917.3
    let lighter = try plan(person(.female, age: 40, cm: 165, kg: 75, .sixOrMore, .lose, target: 65, pace: 1))
    #expect(lighter.kcal == 1918)
}

@Test func aSlowPaceIsNotRefused() throws {
    // 1100 + 1156.25 - 150 + 5 = 2111.25. x 1.725 = 3641.91. 0.1 lb = 0.04536 kg = 49.9 kcal a day. 3592.01, rounded up
    let pace = BodyUnits.kilograms(pounds: 0.1)
    let plan = try plan(person(.male, age: 30, cm: 185, kg: 110, .sixOrMore, .lose, target: 100, pace: pace))
    #expect(plan.kcal == 3593)
    #expect(plan.notes.isEmpty)
}

@Test(arguments: [Profile.Goal.lose, .gain])
func aPaceLostInRoundingIsRefused(goal: Profile.Goal) throws {
    // 798 + 1125 - 200 + 5 = 1728. x 1.375 = 2376 exactly.
    func paced(_ pace: Double) -> Profile {
        person(.male, age: 40, cm: 180, kg: 79.8, .zeroToTwo, goal, target: goal == .gain ? 85 : 75, pace: pace)
    }
    #expect(throws: PlanRefusal.badInput(.pace)) { try plan(paced(0.0005)) }
    // 0.01 x 1100 = 11 kcal a day
    let slowest = try plan(paced(0.01))
    #expect(slowest.kcal == (goal == .gain ? 2387 : 2365))
    #expect(try #require(slowest.goalDate) > today)
}

@Test func theMinimumMayAddWeight() throws {
    // 450 + 925 - 425 - 161 = 789. x 1.375 = 1084.875. (1200 - 1084.875) / 1100 = 0.10466
    let hold = try plan(person(.female, age: 85, cm: 148, kg: 45))
    #expect(hold.kcal == 1200)
    #expect(abs(hold.weeklyChangeKg - 0.10466) < 0.00001)
    #expect(hold.notes == [.raisedToMinimum(kcal: 1200), .minimumAddsWeight(kgPerWeek: hold.weeklyChangeKg)])
    // 0.10466 kg = 0.2307 lb
    #expect(hold.notes[1].text.contains("0.1 kg (0.23 lb) a week"))
    // 250 + 750 - 300 + 5 = 705. x 1.375 = 969.375. (1500 - 969.375) / 1100 = 0.48239, not the 0.1 asked for
    let gain = try plan(person(.male, age: 60, cm: 120, kg: 25, .zeroToTwo, .gain, target: 27, pace: 0.1))
    #expect(abs(gain.weeklyChangeKg - 0.48239) < 0.00001)
    #expect(gain.notes == [.underweight, .raisedToMinimum(kcal: 1500), .minimumAddsWeight(kgPerWeek: gain.weeklyChangeKg)])
}

@Test func paceNotesTellThePaceWeUse() throws {
    // The floor sets this pace, not the 0.7 kg cap.
    let raised = try plan(person(.female, age: 55, cm: 160, kg: 70, .zeroToTwo, .lose, target: 60, pace: 1))
    #expect(raised.notes == [.raisedToMinimum(kcal: 1488)])
    // 500 x 7 / 7700 = 0.4545 kg = 1.002 lb
    let gain = try plan(person(.male, age: 25, cm: 180, kg: 65, .threeToFive, .gain, target: 72, pace: 0.5))
    #expect(gain.notes.map(\.text) == ["We slowed this to 0.45 kg (1.0 lb) a week, about 500 extra kcal a day."])
    // Both show as 0.45 kg.
    #expect(try plan(person(.male, age: 25, cm: 180, kg: 65, .threeToFive, .gain, target: 72, pace: 0.4549)).notes.isEmpty)
}

@Test func noLossPlanWithoutARealDeficit() {
    // 450 + 925 - 425 - 161 = 789. x 1.375 = 1084.9, already under 1200
    let small = person(.female, age: 85, cm: 148, kg: 45, .zeroToTwo, .lose, target: 42, pace: 0.25)
    #expect(throws: PlanRefusal.noSafeDeficit) { try plan(small) }
}

@Test func noLossWhenUnderweight() {
    // 53 / 1.7^2 = 53 / 2.89 = 18.34
    let thin = person(.female, age: 30, cm: 170, kg: 53, .zeroToTwo, .lose, target: 50, pace: 0.25)
    #expect(throws: PlanRefusal.alreadyUnderweight) { try plan(thin) }
}

@Test func noTargetUnderHealthyWeight() throws {
    // 18.5 x 2.89 = 53.465 kg
    func aiming(at target: Double) -> Profile {
        person(.female, age: 30, cm: 170, kg: 60, .zeroToTwo, .lose, target: target, pace: 0.25)
    }
    do {
        _ = try plan(aiming(at: 53.4))
        Issue.record("A target BMI under 18.5 must be refused")
    } catch PlanRefusal.targetUnderweight(let lowest) {
        #expect(abs(lowest - 53.465) < 0.0001)
        // 53.465 / 0.45359237 = 117.87 lb. Both round up.
        #expect(PlanRefusal.targetUnderweight(lowestKg: lowest).reason.contains("53.5 kg (117.9 lb)"))
    }
    #expect(try plan(aiming(at: 53.5)).goal == .lose)
}

@Test func underweightAdultMayGainOrHoldWithANote() throws {
    #expect(try plan(person(.female, age: 30, cm: 170, kg: 50)).notes.contains(.underweight))
    let gain = try plan(person(.female, age: 30, cm: 170, kg: 50, .zeroToTwo, .gain, target: 56, pace: 0.25))
    #expect(gain.goal == .gain)
    #expect(gain.notes.contains(.underweight))
}

@Test(arguments: [Profile.Goal.lose, .gain])
func teensAtAHealthyWeightHoldIt(goal: Profile.Goal) throws {
    let plan = try plan(person(.male, age: 16, cm: 172, kg: 60, .threeToFive, goal, target: 50, pace: 1, .keto))
    #expect(plan.goal == .maintain)
    #expect(plan.notes == [.underEighteen])
    #expect(plan.goalDate == nil)
    // Schofield: 17.686 x 60 + 658.2 = 1719.36. x 1.55 = 2665.0
    #expect(plan.kcal == 2665)
    // Balanced, not keto: 1.2 x 60 = 72. 0.30 x 2665 / 9 = 88.8. (2665 - 288 - 801) / 4 = 394
    #expect(grams(plan) == [72, 89, 394])
}

@Test func aHeavyTeenMayLoseWeightSlowly() throws {
    // 220 lb = 99.79 kg at 175 cm is a BMI of 32.6. WHO's line for overweight at 14 is 21.8 for boys and 22.7 for girls.
    let heavy = person(.male, age: 14, cm: 175, kg: BodyUnits.kilograms(pounds: 220), .zeroToTwo, .lose, target: 80, pace: 1, .keto)
    let ours = try plan(heavy)
    #expect(ours.goal == .lose && ours.goalDate != nil)
    #expect(ours.notes == [.stillGrowing, .lossSlowed(kgPerWeek: 0.5)])
    // Schofield: 17.686 x 99.79 + 658.2 = 2423.1. x 1.375 = 3331.8. - 550 = 2781.8
    #expect(ours.kcal == 2782)
    #expect(ours.carbs > 200)  // balanced, not keto
    let low = ours.changed(toKcal: 900, for: heavy, on: today, calendar: calendar)
    #expect(low.kcal == 2424 && low.weeklyChangeKg < 0 && low.leastKcal == ours.leastKcal)
    #expect(try plan(person(.male, age: 11, cm: 150, kg: 70, .zeroToTwo, .lose, target: 60, pace: 0.5)).goal == .maintain)
    #expect(try plan(person(.male, age: 14, cm: 175, kg: 99, .zeroToTwo, .gain, target: 110, pace: 0.3)).goal == .maintain)
}

@Test func thinTeensGetTheLowWeightNote() throws {
    // 38 / 1.7^2 = 13.1. WHO's lines at 17 are 16.4 for girls and 16.9 for boys.
    let thin = try plan(person(.female, age: 17, cm: 170, kg: 38, .zeroToTwo, .gain, target: 50, pace: 0.25))
    #expect(thin.goal == .maintain)
    #expect(thin.notes == [.underweight, .underEighteen])
    // 20 / 1.4^2 = 10.2, under 13.7
    #expect(try plan(person(.male, age: 10, cm: 140, kg: 20)).notes.contains(.underweight))
    // 28 / 1.4^2 = 14.3 is healthy at 10, though far under 18.5
    #expect(try !plan(person(.male, age: 10, cm: 140, kg: 28)).notes.contains(.underweight))
}

@Test func bothLowWeightLimitsAgree() {
    // At 100 cm, BMI equals weight.
    #expect(BodyMassIndex(kg: GoalPlanner.lowestHealthyBmi, cm: 100).band == .healthy)
    #expect(BodyMassIndex(kg: GoalPlanner.lowestHealthyBmi.nextDown, cm: 100).band == .underweight)
}

@Test(arguments: [Calendar.Identifier.gregorian, .islamicUmmAlQura, .islamicCivil, .hebrew, .buddhist])
func ageIsCountedInGregorianYears(identifier: Calendar.Identifier) throws {
    var teen = slim
    // 17 years and 6 months, but 18 Islamic years
    teen.birthDate = birthday(2008, 6, 15)
    #expect(try GoalPlanner.plan(for: teen, on: today, calendar: zone("UTC", identifier)).goal == .maintain)
    #expect(try GoalPlanner.plan(for: teen, on: day(2026, 6, 15), calendar: zone("UTC", identifier)).goal == .lose)
}

@Test func travelDoesNotChangeAge() throws {
    let tokyo = zone("Asia/Tokyo"), losAngeles = zone("America/Los_Angeles")
    let born = tokyo.date(from: DateComponents(year: 2008, month: 1, day: 2))!
    var teen = slim
    teen.birthDate = StreakTracker.Day(born, calendar: tokyo)
    func goal(onDay date: Int) throws -> Profile.Goal {
        let noon = losAngeles.date(from: DateComponents(year: 2026, month: 1, day: date, hour: 12))!
        return try GoalPlanner.plan(for: teen, on: noon, calendar: losAngeles).goal
    }
    #expect(try goal(onDay: 1) == .maintain)
    #expect(try goal(onDay: 2) == .lose)
}

@Test func birthdayCountsWhereClocksChangeAtMidnight() throws {
    // In São Paulo 19 October 2008 began at 01:00.
    let saoPaulo = zone("America/Sao_Paulo")
    func noon(_ year: Int, _ date: Int) -> Date {
        saoPaulo.date(from: DateComponents(year: year, month: 10, day: date, hour: 12))!
    }
    var teen = slim
    teen.birthDate = StreakTracker.Day(saoPaulo.startOfDay(for: noon(2008, 19)), calendar: saoPaulo)
    #expect(try GoalPlanner.plan(for: teen, on: noon(2026, 18), calendar: saoPaulo).goal == .maintain)
    #expect(try GoalPlanner.plan(for: teen, on: noon(2026, 19), calendar: saoPaulo).goal == .lose)
}

@Test func adultRulesStartOnTheBirthday() throws {
    var profile = person(.male, age: 18, cm: 180, kg: 75, .threeToFive, .lose, target: 70, pace: 0.5)
    #expect(try plan(profile).goal == .lose)
    profile.birthDate = birthday(2008, 1, 2)
    #expect(try plan(profile).goal == .maintain)
}

@Test func youngTeensGetLessSodium() throws {
    #expect(try plan(person(.female, age: 13, cm: 155, kg: 45)).sodiumLimit == 1800)
    #expect(try plan(person(.female, age: 14, cm: 155, kg: 45)).sodiumLimit == 2300)
}

@Test func badInputIsRefused() {
    let good = steadyLoss
    func broken(_ change: (inout Profile) -> Void) -> Profile {
        var copy = good
        change(&copy)
        return copy
    }
    #expect(throws: PlanRefusal.badInput(.age)) { try plan(broken { $0.birthDate = birthday(2027, 1, 1) }) }
    #expect(throws: PlanRefusal.badInput(.height)) { try plan(broken { $0.heightCm = 0 }) }
    #expect(throws: PlanRefusal.badInput(.weight)) { try plan(broken { $0.weightKg = .nan }) }
    #expect(throws: PlanRefusal.badInput(.targetWeight)) { try plan(broken { $0.targetWeightKg = 0 }) }
    #expect(throws: PlanRefusal.badInput(.pace)) { try plan(broken { $0.paceKgPerWeek = 0 }) }
    #expect(throws: PlanRefusal.targetDoesNotFitGoal) { try plan(broken { $0.targetWeightKg = 75 }) }
    #expect(throws: PlanRefusal.targetDoesNotFitGoal) { try plan(broken { $0.goal = .gain }) }
}

// MARK: Diets

@Test func ketoHoldsCarbsAtFifty() throws {
    let plan = try plan(person(.male, age: 40, cm: 180, kg: 80, .zeroToTwo, .maintain, .keto))
    // 1.6 x 80 = 128. (2379 - 512 - 200) / 9 = 185.2
    #expect(grams(plan) == [128, 185, 50])
    // 14 x 2.379 = 33 would not fit, so 25. Sugar can't pass carbs.
    #expect(plan.fiber == 25)
    #expect(plan.sugarLimit == 50)
    #expect(plan.notes == [.ketoCare])
}

@Test func lowCarbStaysUnder130Grams() throws {
    let plan = try plan(person(.male, age: 40, cm: 180, kg: 80, .zeroToTwo, .maintain, .lowCarb))
    // 0.25 x 2379 / 4 = 148.7, so 130. (2379 - 512 - 520) / 9 = 149.7
    #expect(grams(plan) == [128, 150, 130])
}

@Test func highProteinIsCappedAtItsShareOfEnergy() throws {
    // 800 + 1125 - 250 - 161 = 1514. x 1.375 = 2081.75. - 550 = 1531.75, so 1800
    // 2.0 x 80 = 160 g wanted. 0.35 x 1800 / 4 = 157.5
    // 0.25 x 1800 / 9 = 50. (1800 - 632 - 450) / 4 = 179.5
    let plan = try plan(person(.female, age: 50, cm: 180, kg: 80, .zeroToTwo, .lose, target: 70, pace: 0.5, .highProtein))
    #expect(plan.kcal == 1800)
    #expect(grams(plan) == [158, 50, 180])
    #expect(plan.notes == [.raisedToMinimum(kcal: 1800), .proteinCapped(grams: 158)])
}

/// Checks the safety rules over many bodies, not one example.
@Test func everyPlanIsSafe() throws {
    var plans = 0
    for sex in Profile.Sex.allCases {
        for age in [13, 17, 18, 30, 50, 70, 90] {
            for cm in stride(from: 145.0, through: 200, by: 11) {
                for kg in stride(from: 40.0, through: 200, by: 16) {
                    for goal in Profile.Goal.allCases {
                        for diet in Profile.Diet.allCases {
                            for pace in [0.25, 1.5] {
                                let target = goal == .lose ? kg * 0.9 : kg * 1.1
                                let workouts = Profile.Workouts.allCases[plans % 3]
                                let profile = person(sex, age: age, cm: cm, kg: kg, workouts, goal, target: target, pace: pace, diet)
                                guard let plan = try? plan(profile) else { continue }
                                plans += 1
                                let safe = plan.kcal >= (sex == .male ? 1500 : 1200) && plan.kcal >= plan.minimumKcal
                                    // Rounding of the two can add 1.
                                    && plan.kcal - plan.exerciseKcal >= plan.restingKcal - 1
                                    && plan.weeklyChangeKg >= -min(1, kg / 100) - 1e-9 && plan.weeklyChangeKg <= 0.4546
                                    && (plan.goal != .lose || (target / (cm * cm / 10_000) >= 18.5 && plan.weeklyChangeKg < 0))
                                    && (plan.goal != .lose || plan.kcal >= min(1800, plan.maintenanceKcal - 250))
                                    && (age >= 18 || plan.goal == .maintain || (plan.goal == .lose && plan.bmi >= 21.8 && plan.weeklyChangeKg >= -0.5 - 1e-9))
                                let macroKcal = 4 * plan.protein + 4 * plan.carbs + 9 * plan.fat
                                // Whole grams of fat can miss by 4.5 kcal, of carbs by 2.
                                let adds = abs(macroKcal - plan.kcal) <= 5
                                let share = Double(4 * plan.protein) / Double(plan.kcal)
                                let sane = (0.095...0.355).contains(share) && plan.carbs >= 50 && plan.fat >= 30
                                #expect(safe && adds && sane, "\(profile) gave \(plan)")
                            }
                        }
                    }
                }
            }
        }
    }
    #expect(plans > 10_000)
}

// MARK: Day budget

private func food(_ kcal: Double) -> Nutrients { Nutrients(kcal: kcal, protein: 0, carbs: 0, fat: 0) }

/// 1762 kcal, with 249 kcal of workouts a day already in it: 1743 a week.
private let dayPlan: GoalPlan = {
    var ours = try! plan(steadyLoss)
    (ours.kcal, ours.protein, ours.carbs, ours.fat) = (1762, 109, 199, 59)
    return ours
}()

private func budget(
    eaten: [Double], burned: Double = 0, earlier: Double = 0, yesterday: DayLog? = nil,
    addsBurned: Bool = false, rollsOver: Bool = false
) throws -> DayBudget {
    DayBudget(
        plan: dayPlan, today: DayLog(foods: eaten.map(food), burnedKcal: burned, burnedEarlierKcal: earlier),
        yesterday: yesterday, addsBurned: addsBurned, rollsOver: rollsOver)
}

@Test func caloriesLeftAndBalance() throws {
    // 1762 - 600 - 400 = 762
    let under = try budget(eaten: [600, 400])
    #expect(under.caloriesLeft == 762)
    #expect(under.balance == .under)
    #expect(try budget(eaten: [1762]).balance == .met)
    let over = try budget(eaten: [1800])
    #expect(over.caloriesLeft == -38)
    #expect(over.balance == .over)
}

@Test func onlyBurnBeyondThePlanIsAdded() throws {
    // 1500 + 400 - 1743 = 157
    #expect(try budget(eaten: [1000], burned: 400, earlier: 1500, addsBurned: true).caloriesLeft == 919)
    // Only today's burn, not what earlier days already got
    #expect(try budget(eaten: [1000], burned: 400, earlier: 2000, addsBurned: true).caloriesLeft == 1162)
    #expect(try budget(eaten: [1000], burned: 400, addsBurned: true).caloriesLeft == 762)
    #expect(try budget(eaten: [1000], burned: 400, earlier: 1500).caloriesLeft == 762)
}

@Test(arguments: [
    (3, 457.5, 0.0),  // 1372.5, less than the plan counts
    (3, 581.0, 0.0),  // 1743, just what it counts
    (5, 581.0, 1162.0),  // 2905 - 1743
])
func aWeekOfWorkoutsIsPaidOnce(sessions: Int, burned: Double, expected: Double) throws {
    let credits = try (0..<sessions).map {
        try budget(eaten: [], burned: burned, earlier: Double($0) * burned, addsBurned: true).burnedCredit
    }
    #expect(credits.reduce(0, +) == expected)
}

@Test func hugeEntriesDoNotCrash() throws {
    #expect(try budget(eaten: [500], burned: 1e20, addsBurned: true).caloriesLeft == 1_000_000)
    let endless = try budget(eaten: [.infinity])
    #expect(endless.caloriesLeft == -1_000_000)
    #expect(endless.balance == .over)
    // Infinity less infinity is not a number.
    #expect(try budget(eaten: [.infinity], burned: .infinity, addsBurned: true).caloriesLeft == -1_000_000)
}

@Test(arguments: [
    (DayLog(foods: [food(1600)]), 162.0),  // 1762 - 1600
    (DayLog(foods: [food(1000)]), 200.0),  // 762, capped
    (DayLog(foods: [food(881)]), 200.0),  // half the plan
    (DayLog(foods: [food(880)]), 0.0),  // less than half, so not a full log
    (DayLog(foods: [food(5)]), 0.0),  // one coffee
    (DayLog(foods: [food(1900)]), 0.0),  // over, and never taken away
    (DayLog(), 0.0),  // nothing logged
    (DayLog(burnedKcal: 900), 0.0),  // a workout but no food
    (DayLog(foods: [food(0)]), 0.0),  // only water
    (DayLog(foods: [food(1800)], burnedKcal: 400, burnedEarlierKcal: 1500), 119.0),  // 1762 + 157 - 1800
] as [(DayLog, Double)])
func rollover(yesterday: DayLog, expected: Double) throws {
    let budget = try budget(eaten: [], yesterday: yesterday, addsBurned: true, rollsOver: true)
    #expect(budget.rolledOver == expected)
    #expect(budget.caloriesLeft == 1762 + Int(expected))
}

@Test func rolloverNeedsItsSwitchAndAYesterday() throws {
    #expect(try budget(eaten: [], yesterday: DayLog(foods: [food(1000)])).rolledOver == 0)
    #expect(try budget(eaten: [], yesterday: nil, rollsOver: true).rolledOver == 0)
}

@Test func macroProgress() throws {
    let lunch = Nutrients(kcal: 500, protein: 54.5, carbs: 45, fat: 14.75, sodium: 1150)
    let budget = DayBudget(
        plan: dayPlan, today: DayLog(foods: [lunch, lunch]), yesterday: nil, addsBurned: false, rollsOver: false)
    // Goals are 109, 199 and 59 g
    #expect(budget.protein.fraction == 1)
    #expect(budget.carbs.left == 109)
    #expect(budget.fat.fraction == 0.5)
    #expect(budget.sodium?.left == 0)
    // No food listed fiber, and unknown is not zero.
    #expect(budget.fiber == nil)
}

// MARK: Units

@Test func unitsConvert() {
    // 1 lb = 0.45359237 kg and 1 in = 2.54 cm, both exact
    #expect(abs(BodyUnits.kilograms(pounds: 150) - 68.0388555) < 1e-9)
    #expect(abs(BodyUnits.pounds(kilograms: 70) - 154.3236) < 0.0001)
    // 5 x 12 + 7 = 67 in. x 2.54 = 170.18
    #expect(abs(BodyUnits.centimeters(feet: 5, inches: 7) - 170.18) < 1e-9)
    #expect(BodyUnits.feetAndInches(centimeters: 170.18) == (5, 7))
    // 182 / 2.54 = 71.65 in, which is 6 ft 0 in and not 5 ft 12 in
    #expect(BodyUnits.feetAndInches(centimeters: 182) == (6, 0))
}

@Test func aFoodWithUnknownSodiumMarksTheDayAsAtLeast() throws {
    let known = Nutrients(kcal: 200, protein: 10, carbs: 20, fat: 9, fiber: 3, sugar: 2, sodium: 300)
    let unknown = Nutrients(kcal: 100, protein: 5, carbs: 10, fat: 4, fiber: 1, sugar: 1)
    let budget = DayBudget(plan: dayPlan, today: DayLog(foods: [known, unknown]), yesterday: nil, addsBurned: false, rollsOver: false)
    #expect(budget.sodium?.eaten == 300)
    #expect(budget.sodium?.isPartial == true)
    #expect(budget.fiber?.isPartial == false)
}
