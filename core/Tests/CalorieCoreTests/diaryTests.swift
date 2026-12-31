import Foundation
import Testing
@testable import CalorieCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    calendar.firstWeekday = 2
    return calendar
}()
private let noon = calendar.date(from: DateComponents(year: 2027, month: 1, day: 13, hour: 12))!  // a Wednesday
private let today = Day(noon, calendar: calendar)
private func plan(_ kcal: Int) -> GoalPlan {
    var plan = try! GoalPlanner.plan(
        for: Profile(sex: .female, birthDate: Day(number: 7000), heightCm: 168, weightKg: 66, workouts: .threeToFive, goal: .maintain, targetWeightKg: 66, paceKgPerWeek: 0),
        on: noon, calendar: calendar)
    plan.kcal = kcal
    return plan
}
private func food(_ kcal: Double, _ title: String = "Soup", days: Int = 0, origin: LoggedMeal.Origin = .search, id: UUID = UUID()) -> LoggedMeal {
    let analysis = MealAnalysis(name: title, grams: 100, per100: Nutrients(kcal: kcal, protein: 10, carbs: 10, fat: 5), source: .user)
    return LoggedMeal(id: id, date: noon.addingTimeInterval(Double(days) * 86_400), calendar: calendar, origin: origin, meal: analysis)
}
private func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("diary-\(UUID().uuidString)") }

@Test func loggingAgainWithTheSameIdReplacesTheMealOnAnyDay() {
    var diary = Diary()
    let id = UUID()
    diary.log(food(300, days: -1, id: id))
    diary.log(food(450, id: id))
    #expect(diary[today].total.kcal == 450)
    #expect(diary[today.adding(-1)].meals.isEmpty)
    #expect(diary.loggedDays == [today])
    diary.remove(mealId: id)
    #expect(diary.days.isEmpty)
}

@Test func aNewPlanLeavesEarlierDaysAlone() {
    var diary = Diary()
    diary.setPlan(plan(2000), profile: nil, today: today.adding(-5))
    diary.log(food(1990, days: -1))
    diary.log(food(1990))
    #expect(diary.daysOnGoal(calendar: calendar) == [today, today.adding(-1)])
    diary.setPlan(plan(2600), profile: nil, today: today)
    #expect(diary.budget(on: today.adding(-1), calendar: calendar)?.calories.goal == 2000)
    #expect(diary.budget(on: today, calendar: calendar)?.calories.goal == 2600)
    #expect(diary.goalStreak(now: noon, calendar: calendar).current == 1)
    #expect(diary.loggingStreak(now: noon, calendar: calendar).current == 2)
}

@Test func editingTheOnlyMealOfADayKeepsThePlanOfThatDay() {
    var diary = Diary()
    let id = UUID()
    diary.setPlan(plan(2500), profile: nil, today: today.adding(-5))
    diary.log(food(2500, days: -1, id: id))
    diary.setPlan(plan(1800), profile: nil, today: today)
    diary.log(food(2450, days: -1, id: id))
    #expect(diary.budget(on: today.adding(-1), calendar: calendar)?.calories.goal == 2500)
}

@Test func burnedCaloriesCountOnceTheWeekPassesThePlan() {
    var diary = Diary()
    let plan = plan(2000)
    diary.setPlan(plan, profile: nil, today: today)
    diary.about.settings.addsBurned = true
    let planned = 7 * Double(plan.exerciseKcal)
    diary.log(Exercise(date: noon, name: "Run", minutes: nil, met: nil, kcal: planned), on: today.adding(-1))
    diary.log(Exercise(date: noon, name: "Run", minutes: nil, met: nil, kcal: 250), on: today)
    #expect(diary.budget(on: today, calendar: calendar)?.calories.goal == 2250)
    diary.log(Exercise(date: noon, name: "Run", minutes: nil, met: nil, kcal: planned), on: today.adding(-3))  // Sunday: last week
    #expect(diary.budget(on: today, calendar: calendar)?.calories.goal == 2250)
}

@Test func recentMealsListEachTitleOnceNewestFirst() {
    var diary = Diary()
    for (title, days) in [("Soup", -3), ("Toast", -2), ("soup", -1), ("Rice", 0)] { diary.log(food(200, title, days: days)) }
    #expect(diary.recentMeals().map(\.meal.title) == ["Rice", "soup", "Toast"])
    #expect(diary.recentMeals(limit: 1).count == 1)
}

@Test func milestonesAreGivenOnce() {
    var diary = Diary()
    diary.log(food(200, origin: .barcode))
    #expect(Set(diary.collectMilestones(now: noon, calendar: calendar).map(\.id)) == ["meals1", "firstBarcode"])
    #expect(diary.collectMilestones(now: noon, calendar: calendar).isEmpty)
}

@Test func theDiaryComesBackFromDiskAndOnlyChangedMonthsAreWritten() throws {
    let store = try DiaryStore(folder: folder())
    defer { try? FileManager.default.removeItem(at: store.folder) }
    var diary = Diary()
    diary.setPlan(plan(2000), profile: nil, today: today)
    diary.about.settings.provider = .routine
    diary.log(food(300, days: -20))
    diary.log(food(400))
    diary.log(WeightEntry(date: noon, kg: 66, calendar: calendar))
    try store.save(diary, replacing: Diary())
    #expect(try store.load() == diary)
    let december = store.folder.appendingPathComponent("days/2026-12.json"), january = store.folder.appendingPathComponent("days/2027-01.json")
    try FileManager.default.removeItem(at: december)
    var changed = diary
    changed.log(food(500))
    try store.save(changed, replacing: diary)
    #expect(!FileManager.default.fileExists(atPath: december.path) && FileManager.default.fileExists(atPath: january.path))
}

@Test func aBrokenFileStopsTheLoad() throws {
    let store = try DiaryStore(folder: folder())
    defer { try? FileManager.default.removeItem(at: store.folder) }
    try Data("{".utf8).write(to: store.folder.appendingPathComponent("days/2027-01.json"))
    #expect(throws: (any Error).self) { try store.load() }
    #expect(try store.loadQueue() == MealQueue())
    try Data("{".utf8).write(to: store.folder.appendingPathComponent("queue.json"))
    #expect(throws: (any Error).self) { try store.loadQueue() }
}

@Test func photosNobodyUsesGoAfterADay() throws {
    let store = try DiaryStore(folder: folder())
    defer { try? FileManager.default.removeItem(at: store.folder) }
    let kept = try store.savePhoto(Data([1])), dropped = try store.savePhoto(Data([2]))
    var diary = Diary(), meal = food(100)
    meal.photo = kept
    diary.log(meal)
    store.removeUnusedPhotos(diary)
    #expect(FileManager.default.fileExists(atPath: store.photoFile(dropped).path))
    store.removeUnusedPhotos(diary, waiting: [dropped], now: Date().addingTimeInterval(90_000))
    #expect(FileManager.default.fileExists(atPath: store.photoFile(dropped).path))
    store.removeUnusedPhotos(diary, now: Date().addingTimeInterval(90_000))
    #expect(!FileManager.default.fileExists(atPath: store.photoFile(dropped).path))
    #expect(FileManager.default.fileExists(atPath: store.photoFile(kept).path))
    #expect(store.photoFile("../about.json").deletingLastPathComponent().lastPathComponent == "photos")
}

@Test func settingsFromAnOlderVersionKeepWhatTheyHave() throws {
    let old = Data(#"{"provider":"apiKey","rollsOver":true,"look":"sepia"}"#.utf8)
    let settings = try JSONDecoder().decode(Settings.self, from: old)
    #expect(settings.provider == .apiKey && settings.rollsOver && settings.waitsForReset && settings.look == .automatic)
}

// MARK: The queue with a routine

@Test func aLimitStopsNewMealsButNotAnswersOnTheirWay() {
    var queue = MealQueue()
    let first = queue.add(MealRequest(note: "a"), at: noon), second = queue.add(MealRequest(note: "b"), at: noon)
    queue.start(first.id, relayId: "m1", at: noon)
    #expect(queue.next(at: noon)?.id == second.id)
    queue.fail(second.id, with: ModelError.rateLimited(retryAfter: 600), at: noon)
    #expect(queue.next(at: noon) == nil && queue.isAtLimit)
    #expect(queue.inHand.map(\.id) == [first.id])
    queue.fail(first.id, with: ModelError.network("offline"), at: noon)
    #expect(queue.inHand.map(\.id) == [first.id])  // the answer still waits on the relay
    queue.fail(first.id, with: ModelError.server(status: 401, message: "Sign in again."), at: noon)
    #expect(queue.inHand.isEmpty && queue.meals[0].problem == "Sign in again.")
    queue.retryAll()
    #expect(queue.inHand.map(\.id) == [first.id])  // collected after the sign-in, not started again
    queue.fail(first.id, with: ModelError.badAnswer("gone"), at: noon)
    #expect(queue.inHand.isEmpty && queue.meals.count == 2)
    queue.start(first.id, relayId: "m2", at: noon)
    queue.takeBack()
    #expect(queue.next(at: noon)?.id == first.id)
}

@Test func aRoutineThatNeverAnswersIsGivenUp() async throws {
    var queue = MealQueue()
    let meal = queue.add(MealRequest(note: "a"), at: noon)
    queue.start(meal.id, relayId: "m1", at: noon)
    struct Waiting: HttpTransport {
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            (Data(#"{"state":"waiting"}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }
    let client = RoutineClient(routine: .init(id: "r", token: "t"), relay: URL(string: "https://relay.example.com")!, transport: Waiting()) { "signIn" }
    let counter = MealCounter(.routine(client))
    guard case .working("m1") = try await counter.work(on: queue.inHand[0], now: noon.addingTimeInterval(60)) else { Issue.record("not working"); return }
    await #expect(throws: ModelError.badAnswer("The routine did not answer.")) { try await counter.work(on: queue.inHand[0], now: noon.addingTimeInterval(1900)) }
}

@Test func aRelayThatIsShutHoldsAMealNoLongerThanARoutineNeeds() async throws {
    var queue = MealQueue()
    let meal = queue.add(MealRequest(note: "a"), at: noon)
    queue.start(meal.id, relayId: "m1", at: noon)
    struct Shut: HttpTransport {
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            (Data(), HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "864000"])!)
        }
    }
    let client = RoutineClient(routine: .init(id: "r", token: "t"), relay: URL(string: "https://relay.example.com")!, transport: Shut()) { "signIn" }
    let counter = MealCounter(.routine(client))
    await #expect(throws: ModelError.rateLimited(retryAfter: 864_000)) { try await counter.work(on: queue.inHand[0], now: noon.addingTimeInterval(60)) }
    await #expect(throws: ModelError.badAnswer("The routine did not answer.")) { try await counter.work(on: queue.inHand[0], now: noon.addingTimeInterval(1900)) }
}

@Test func aDayFromBeforeWaterWasDroppedStillOpens() throws {
    var diary = Diary()
    diary.setPlan(plan(2000), profile: nil, today: today)
    diary.log(food(400))
    var record = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(diary[today])) as? [String: Any])
    record["water"] = [["id": UUID().uuidString, "date": 0, "day": ["number": today.number], "ml": 350]]
    #expect(try JSONDecoder().decode(DayRecord.self, from: JSONSerialization.data(withJSONObject: record)) == diary[today])
    var old = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan(2000))) as? [String: Any])
    old["waterMl"] = 1600
    #expect(try JSONDecoder().decode(GoalPlan.self, from: JSONSerialization.data(withJSONObject: old)) == plan(2000))
}

@Test func weightsFromAppleHealthFillTheDaysWithoutOne() throws {
    func weight(_ kg: Double, days: Int, hours: Double = 0) -> WeightEntry {
        WeightEntry(date: noon.addingTimeInterval(Double(days) * 86_400 + hours * 3600), kg: kg, calendar: calendar)
    }
    var diary = Diary()
    let typed = weight(80, days: -10), gone = weight(70, days: -3)
    diary.log(typed)
    diary.about.deletedIds = [gone.id]
    let old = weight(95, days: -900), early = weight(79, days: -5), late = weight(78.5, days: -5, hours: 2)
    diary.takeIn(healthWeights: [late, old, weight(81, days: -10, hours: 1), early, gone])
    #expect(diary.about.weights.map(\.kg) == [95, 80, 78.5])
    #expect(diary.startKg == 80)  // not the weight of years ago
    let before = diary
    diary.takeIn(healthWeights: [old, early, late])
    #expect(diary == before)
    // A later reading of the same day takes the place of the one from this morning.
    let evening = weight(78, days: -5, hours: 5)
    diary.takeIn(healthWeights: [old, early, late, evening])
    #expect(diary.about.weights.map(\.kg) == [95, 80, 78])
}
