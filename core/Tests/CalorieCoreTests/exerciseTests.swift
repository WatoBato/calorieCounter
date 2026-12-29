import Foundation
import Testing
@testable import CalorieCore

private let noon = Date(timeIntervalSince1970: 1_767_268_800) // 2026-01-01 12:00 UTC
private let mile = 1609.344

private struct FakeClient: ModelClient {
    let json: String
    func answer(_ request: ModelRequest) async throws -> ModelReply { ModelReply(json: Data(json.utf8)) }
}

private struct FailingClient: ModelClient {
    func answer(_ request: ModelRequest) async throws -> ModelReply { throw ModelError.missingKey }
}

@Test func burnLeavesOutRest() {
    // (5 - 1) x 3.5 x 80 / 200 x 60 = 336
    let lift = Exercise(date: noon, activity: .weightLifting, effort: .medium, minutes: 60, weightKg: 80)
    #expect(lift.met == 5)
    #expect(abs(lift.kcal - 336) < 0.001)
    #expect(Exercise.netKcal(met: 1, minutes: 60, weightKg: 80) == 0)
    #expect(Exercise.netKcal(met: 0.9, minutes: 60, weightKg: 80) == 0)
    #expect(Exercise.netKcal(met: 5, minutes: -10, weightKg: 80) == 0)
}

@Test func runUsesItsSpeed() {
    // 10 km in an hour is 6.21 mph, 9.3 MET: 8.3 x 3.5 x 70 / 200 x 60 = 610.05
    let run = Exercise(date: noon, runMeters: 10_000, minutes: 60, weightKg: 70)
    #expect(run.met == 9.3)
    #expect(abs(run.kcal - 610.05) < 0.001)
}

// Minutes for one mile, then the Compendium's code and MET for that pace.
@Test(arguments: [
    (40.0, "17151", 2.3), (22.5, "12026", 3.3), (20.0, "17190", 3.8), (16.0, "17200", 4.8), (12.0, "12030", 8.5), (10.0, "12050", 9.3), (9.0, "12060", 10.5),
    (8.5, "12070", 11.0), (8.0, "12080", 11.8), (7.5, "12090", 12.0), (7.0, "12100", 12.5), (6.5, "12110", 13.0),
    (6.0, "12115", 14.8), (5.0, "12132", 18.5), (3.0, "12135", 23.0),
])
func paceFindsItsBand(minutes: Double, code: String, met: Double) {
    let level = Exercise.runLevel(meters: mile, minutes: minutes)
    #expect(level.code == code)
    #expect(level.met == met)
}

@Test func slowRunsBurnNoLessThanAWalk() {
    // 5 km in 48 min is 3.9 mph, 4.8 MET: 3.8 x 3.5 x 70 / 200 x 48 = 223.44, as for the brisk walk.
    let run = Exercise(date: noon, runMeters: 5000, minutes: 48, weightKg: 70)
    let walk = Exercise(date: noon, activity: .walking, effort: .high, minutes: 48, weightKg: 70)
    #expect(abs(run.kcal - 223.44) < 0.001)
    #expect(run.kcal == walk.kcal)
    let mets = (10...150).map { Exercise.runLevel(meters: mile * Double($0) / 10, minutes: 60).met }
    #expect(zip(mets, mets.dropFirst()).allSatisfy { $0 <= $1 })
}

@Test func emptyRunBurnsNothing() {
    #expect(Exercise(date: noon, runMeters: 0, minutes: 0, weightKg: 70).kcal == 0)
    #expect(Exercise(date: noon, runMeters: 5000, minutes: 0, weightKg: 70).kcal == 0)
}

@Test(arguments: Exercise.Activity.allCases)
func moreEffortBurnsMore(activity: Exercise.Activity) {
    let mets = Exercise.Effort.allCases.map { activity.level($0).met }
    #expect(mets[0] < mets[1] && mets[1] < mets[2])
}

@Test func typedKcalIsKept() throws {
    let typed = Exercise(date: noon, name: "Kayak trip", minutes: nil, met: nil, kcal: 250)
    let copy = try JSONDecoder().decode(Exercise.self, from: JSONEncoder().encode(typed))
    #expect(copy == typed)
    #expect(copy.kcal == 250)
}

@Test func describedWorkoutBecomesExercise() async throws {
    let client = FakeClient(json: #"{"isExercise": true, "activity": " Bouldering ", "met": 8.8, "minutes": 45}"#)
    let guess = try await ExerciseGuess.describe("45 min of hard bouldering", with: client)
    #expect(guess == ExerciseGuess(name: "Bouldering", met: 8.8, minutes: 45))
    // 7.8 x 3.5 x 70 / 200 x 45 = 429.975
    #expect(abs(Exercise(date: noon, guess: guess, weightKg: 70).kcal - 429.975) < 0.001)
}

@Test(arguments: [(0.2, 0.0, 1.0, 1.0), (60.0, 9000.0, 23.0, 1440.0), (-4.0, -4.0, 1.0, 1.0), (7.0, 30.0, 7.0, 30.0)])
func wildAnswersAreClamped(met: Double, minutes: Double, wantMet: Double, wantMinutes: Double) throws {
    let json = #"{"isExercise": true, "activity": "Rowing", "met": \#(met), "minutes": \#(minutes)}"#
    let guess = try ExerciseGuess.decode(Data(json.utf8))
    #expect(guess.met == wantMet)
    #expect(guess.minutes == wantMinutes)
}

@Test(arguments: [
    #"{"isExercise": false, "activity": "", "met": 1, "minutes": 1}"#,
    #"{"isExercise": true, "activity": "  ", "met": 5, "minutes": 30}"#,
    #"{"isExercise": true, "activity": "Judo", "met": 5}"#,
    "not json",
])
func badAnswersThrow(json: String) async {
    await #expect { try await ExerciseGuess.describe("two slices of pizza", with: FakeClient(json: json)) } throws: { error in
        if case ModelError.badAnswer = error { true } else { false }
    }
}

@Test func clientErrorsPassThrough() async {
    await #expect(throws: ModelError.missingKey) { try await ExerciseGuess.describe("a swim", with: FailingClient()) }
}

@Test func describeRequestIsWellFormed() throws {
    let request = ExerciseGuess.request(for: "45 min of hard bouldering")
    #expect(request.userText == "45 min of hard bouldering")
    #expect(request.system.contains("- Tennis: 5.0, 6.8, 8.0"))
    let schema = try #require(try JSONSerialization.jsonObject(with: Data(request.schemaJson.utf8)) as? [String: Any])
    let keys = try #require(schema["properties"] as? [String: Any]).keys
    #expect(Set(try #require(schema["required"] as? [String])) == Set(keys))
    #expect(schema["additionalProperties"] as? Bool == false)
}

@Test func waterAddsUpByTheDayItWasDrunk() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    // Noon UTC is 4 am in Los Angeles, so 5 hours before is the day before.
    var drinks = [
        Water(date: noon, ml: 500, calendar: calendar), Water(date: noon.addingTimeInterval(3600), ml: 250, calendar: calendar),
        Water(date: noon.addingTimeInterval(-5 * 3600), ml: 1000, calendar: calendar),
    ]
    // Saved days stay put, even when read back in Tokyo.
    drinks = try JSONDecoder().decode([Water].self, from: JSONEncoder().encode(drinks))
    let total = Water.totalMl(drinks, on: StreakTracker.Day(noon, calendar: calendar))
    #expect(total == 750)
    #expect(Water.goalShare(totalMl: total, goalMl: 2000) == 0.375)
    #expect(Water.goalShare(totalMl: total, goalMl: 500) == 1.5)
    #expect(Water.goalShare(totalMl: total, goalMl: 0) == 0)
}

@Test func ouncesConvert() {
    // A US gallon is 128 fl oz, or 3785.411784 ml.
    #expect(abs(Water.ml(flOz: 128) - 3785.411784) < 1e-6)
    #expect(abs(Water(date: noon, ml: 3785.411784, calendar: Calendar(identifier: .gregorian)).flOz - 128) < 1e-9)
}

@Test(arguments: [(Water.Preset.cup, 8.0), (.glass, 12.0), (.bottle, 17.0), (.largeBottle, 25.0)])
func presetsAreRoundInOunces(preset: Water.Preset, ounces: Double) {
    #expect(abs(preset.ml - Water.ml(flOz: ounces)) < 5)
}
