import Testing
@testable import CalorieCore

@Test(arguments: [
    ("45 minutes of hard tennis", .tennis, .high, 45), ("Tennis, 45min", .tennis, nil, 45), ("Easy 30-minute bike ride", .cycling, .low, 30),
    ("1 h 20 yoga", .yoga, nil, 80), ("1h20 yoga", .yoga, nil, 80), ("yoga 1h 20m", .yoga, nil, 80),
    ("hiking for 2 hours and 15 minutes", .hiking, nil, 135), ("An hour and a half of basketball", .basketball, nil, 90),
    ("swam for half an hour", .swimming, nil, 30), ("a half hour swim", .swimming, nil, 30), ("1½ hours of rowing", .rowing, nil, 90),
    ("One and a half hours on the rowing machine", .rowing, nil, 90), ("walked 1,5 hours", .walking, nil, 90),
    ("three quarters of an hour of brisk walking", .walking, .high, 45),
    ("I did forty-five minutes of heavy weight lifting", .weightLifting, .high, 45),
    ("High intensity interval training, twenty min", .hiit, nil, 20), ("Went for a walk this morning, an hour", .walking, nil, 60),
    ("I’ve played football for 2 h", .soccer, nil, 120), ("jogged for 25 minutes", .run, .low, 25), ("power yoga 1 hour", .yoga, .high, 60),
] as [(String, Exercise.Activity, Exercise.Effort?, Double)])
func readsPlainWorkouts(text: String, activity: Exercise.Activity, effort: Exercise.Effort?, minutes: Double) {
    let found = ExerciseText(text)
    #expect(found.activity == activity)
    #expect(found.effort == effort)
    #expect(found.minutes == minutes)
    #expect(found.meters == nil)
    #expect(found.isSure)
}

@Test(arguments: [
    ("ran 5 km in 28 minutes", 5000, 28), ("28 min run, 5k", 5000, 28), ("a 3.1 mile run in half an hour", 4988.966, 30),
    ("ran 1 h 10 km", 10_000, 60), ("30 min run at 10 km/h", 5000, 30), ("running at 6 mph for 30 minutes", 4828.032, 30),
    ("ran 10 km at 15 km/h", 10_000, 40),
])
func readsTheDistanceOfARun(text: String, meters: Double, minutes: Double) throws {
    let found = ExerciseText(text)
    #expect(found.activity == .run)
    #expect(abs(try #require(found.meters) - meters) < 0.01)
    #expect(found.minutes == minutes)
    #expect(found.isSure)
}

@Test func guessesTheTimeOfARun() {
    let found = ExerciseText("ran 3 miles")
    #expect(found.minutes == 30)
    #expect(!found.isSure)
}

// The AI looks at these when there is one. Without it, the parts that were found still help.
@Test(arguments: [
    ("30 min of table tennis", .tennis, 30), ("20 min run and 20 min yoga", .run, 20), ("tennis", .tennis, nil),
    ("45 minutes of climbing", nil, 45), ("cycled 20 km in an hour", .cycling, 60), ("cycled 30 km at 20 km/h", .cycling, 90),
    ("not a hard run, 30 min", .run, 30),
    ("10 min run then 20 min run", .run, 10), ("run for 3000 minutes", .run, nil), ("", nil, nil), ("chicken soup", nil, nil),
] as [(String, Exercise.Activity?, Double?)])
func isUnsureOfTheRest(text: String, activity: Exercise.Activity?, minutes: Double?) {
    let found = ExerciseText(text)
    #expect(found.activity == activity)
    #expect(found.minutes == minutes)
    #expect(!found.isSure)
}

@Test func distanceSetsTheEffort() {
    #expect(Exercise.runEffort(meters: 5000, minutes: 45) == .low)
    #expect(Exercise.runEffort(meters: 5000, minutes: 30) == .medium)
    #expect(Exercise.runEffort(meters: 5000, minutes: 22) == .high)
}
