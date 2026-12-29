import Foundation
import Testing
@testable import CalorieCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    return calendar
}()
private let start = Date(timeIntervalSince1970: 1_780_000_000)
private let today = Day(start, calendar: calendar)

private func meal(_ title: String, _ kcal: Double = 300, id: UUID = UUID(), days: Int = 0) -> LoggedMeal {
    let analysis = MealAnalysis(name: title, grams: 100, per100: Nutrients(kcal: kcal, protein: 10, carbs: 10, fat: 5), source: .published(url: "https://example.com/menu"))
    return LoggedMeal(id: id, date: start.addingTimeInterval(Double(days) * 86_400), calendar: calendar, origin: .photo, meal: analysis, photo: "a.jpg")
}

/// Keeps documents the way the accounts service does: the newest wins, a delete leaves a mark, and pages are small.
private actor Account: HttpTransport {
    private var documents: [String: (item: [String: Any], date: Date, seq: Int)] = [:]
    private var seq = 0
    var isOnline = true
    private(set) var pushes = 0

    func setOnline(_ isOnline: Bool) { self.isOnline = isOnline }
    var live: Int { documents.values.filter { $0.item["deleted"] as? Bool != true }.count }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard isOnline else { throw URLError(.notConnectedToInternet) }
        #expect(request.url!.path == "/me/data/tare" && request.value(forHTTPHeaderField: "Authorization") == "Bearer t")
        var reply: [String: Any] = [:]
        if request.httpMethod == "POST" {
            pushes += 1
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            for item in body["changes"] as! [[String: Any]] {
                let key = "\(item["collection"]!)/\(item["key"]!)"
                let date = try Date(item["updatedAt"] as! String, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
                if let old = documents[key], old.date >= date { continue }
                seq += 1
                documents[key] = (item, date, seq)
            }
        } else {
            let since = Int(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems![0].value!)!
            let newer = documents.values.filter { $0.seq > since }.sorted { $0.seq < $1.seq }
            reply = ["items": newer.prefix(3).map(\.item), "cursor": newer.prefix(3).last?.seq ?? since, "more": newer.count > 3]
        }
        return (try JSONSerialization.data(withJSONObject: reply), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

/// A phone that syncs the way the app does.
private struct Phone {
    var diary = Diary()
    var sync: DiarySync
    let cloud: DiaryCloud

    init(_ account: any HttpTransport, _ diary: Diary = Diary(), address: String = "https://accounts.example.com", token: String = "t") {
        self.diary = diary
        sync = DiarySync(joining: diary)
        cloud = DiaryCloud(accounts: TransbayAccounts(address: URL(string: address)!, transport: account), accountId: SignIn.claims(of: token)?.sub) { token }
    }

    mutating func change(at now: Date, _ edit: (inout Diary) -> Void) {
        let old = diary
        edit(&diary)
        sync.note(old, diary, at: now)
    }

    /// False when another phone deleted the copy.
    @discardableResult mutating func meet(at now: Date) async throws -> Bool {
        let (changes, cursor) = try await cloud.pull(since: sync.cursor)
        guard sync.apply(changes, cursor: cursor, to: &diary, now: now, today: Day(now, calendar: calendar)) else { return false }
        while !sync.waiting.isEmpty {
            let changes = sync.outgoing(diary, limit: 4)
            try await cloud.push(changes)
            sync.sent(changes)
        }
        return true
    }
}

private func fullDiary() throws -> Diary {
    var diary = Diary()
    let profile = Profile(sex: .female, birthDate: Day(number: 7000), heightCm: 168, weightKg: 66, workouts: .threeToFive, goal: .maintain, targetWeightKg: 66, paceKgPerWeek: 0)
    var plan = try GoalPlanner.plan(for: profile, on: start, calendar: calendar)
    diary.setPlan(plan, profile: profile, today: today.adding(-3))
    for days in -3...0 { diary.log(meal("Meal \(days)", days: days)) }
    diary.log(Exercise(date: start, activity: .run, effort: .high, minutes: 30, weightKg: 66), on: today)
    diary.log(Water(date: start, ml: 350, calendar: calendar))
    diary.log(WeightEntry(date: start, kg: 66, calendar: calendar))
    diary.setSteps(5000, on: today)
    diary.about.saved = [SavedFood(meal: meal("Toast").meal)]
    diary.about.milestones = ["meals1"]
    diary.about.settings.hasStarted = true
    plan.kcal = 1900
    diary.setPlan(plan, profile: nil, today: today)  // earlier days keep the old plan
    return diary
}

@Test func aNewPhoneGetsTheWholeDiary() async throws {
    let account = Account()
    var first = Phone(account, try fullDiary())
    first.diary.about.settings.provider = .routine
    first.diary.about.settings.units = .us
    try await first.meet(at: start)
    var second = Phone(account)
    second.diary.about.settings.provider = .apiKey
    try await second.meet(at: start.addingTimeInterval(60))
    #expect(second.diary.days == first.diary.days)
    #expect(second.diary.about.weights == first.diary.about.weights && second.diary.about.saved == first.diary.about.saved)
    #expect(second.diary.about.plan?.kcal == 1900 && second.diary.plan(on: today.adding(-2)) == first.diary.plan(on: today.adding(-2)))
    #expect(second.diary.about.settings.units == .us && second.diary.about.settings.provider == .apiKey)  // keys stay on their phone
    let pushes = await account.pushes
    try await first.meet(at: start.addingTimeInterval(120))
    try await second.meet(at: start.addingTimeInterval(130))
    #expect(await account.pushes == pushes)  // nothing goes round in circles
}

@Test func twoPhonesEndUpTheSame() async throws {
    let account = Account(), shared = meal("Soup")
    var first = Phone(account), second = Phone(account)
    first.change(at: start) { $0.log(shared) }
    try await first.meet(at: start)
    try await second.meet(at: start)
    // Both change the same meal while offline. The later change wins, whoever syncs first.
    var small = shared, large = shared
    small.meal.servings = 0.5
    large.meal.servings = 2
    first.change(at: start.addingTimeInterval(20)) { $0.log(small) }
    second.change(at: start.addingTimeInterval(10)) { $0.log(large) }
    second.change(at: start.addingTimeInterval(11)) { $0.log(meal("Tea", 2)) }
    for _ in 0..<2 {
        try await first.meet(at: start.addingTimeInterval(30))
        try await second.meet(at: start.addingTimeInterval(31))
    }
    #expect(first.diary.days == second.diary.days)
    #expect(second.diary.meal(shared.id)?.meal.servings == 0.5 && second.diary[today].meals.count == 2)
    // A delete goes round too.
    second.change(at: start.addingTimeInterval(40)) { $0.remove(mealId: shared.id) }
    try await second.meet(at: start.addingTimeInterval(41))
    try await first.meet(at: start.addingTimeInterval(42))
    #expect(first.diary.meal(shared.id) == nil && first.diary[today].meals.count == 1)
}

@Test func joiningKeepsWhatBothHave() async throws {
    let account = Account()
    var first = Phone(account)
    first.change(at: start) { $0.log(meal("Theirs")) }
    try await first.meet(at: start)
    var own = Diary()
    own.log(meal("Mine", days: -400))
    var second = Phone(account, own)
    try await second.meet(at: start.addingTimeInterval(5))
    #expect(Set(second.diary.recentMeals().map(\.meal.title)) == ["Theirs", "Mine"])
    try await first.meet(at: start.addingTimeInterval(6))
    #expect(first.diary.days == second.diary.days)
}

@Test func deletingTheCopyLeavesEveryPhoneItsDiary() async throws {
    let account = Account()
    var first = Phone(account, try fullDiary())
    try await first.meet(at: start)
    var second = Phone(account)
    try await second.meet(at: start)
    let kept = second.diary
    try await first.cloud.deleteAll(now: start.addingTimeInterval(60))
    #expect(await account.live == 1)  // only the mark that says so
    // The first phone starts again with an empty diary, before the second hears of it.
    var again = Phone(account)
    #expect(try await again.meet(at: start.addingTimeInterval(70)))
    #expect(try await second.meet(at: start.addingTimeInterval(80)) == false)
    #expect(second.diary == kept)
    // Saving again starts afresh, and brings the other phone nothing but its own.
    second.sync = DiarySync(joining: second.diary)
    #expect(try await second.meet(at: start.addingTimeInterval(120)))
    #expect(second.diary == kept)
    #expect(try await again.meet(at: start.addingTimeInterval(130)))
    #expect(again.diary.days == kept.days)
    // Once more, from a phone whose clock is five hours behind.
    try await again.cloud.deleteAll(now: start.addingTimeInterval(-5 * 3600))
    #expect(await account.live == 1)
    #expect(try await second.meet(at: start.addingTimeInterval(140)) == false)
    #expect(second.diary == kept)
}

@Test func aDeleteThatFailsHalfWayLosesNothing() async throws {
    let account = Account(), edited = meal("Soup"), dropped = meal("Tea")
    var phone = Phone(account)
    phone.change(at: start) { $0.log(edited); $0.log(dropped); $0.log(meal("Rice")) }
    try await phone.meet(at: start)
    var large = edited
    large.meal.servings = 2
    phone.change(at: start.addingTimeInterval(10)) { $0.log(large); $0.remove(mealId: dropped.id) }
    try await phone.cloud.deleteAll(now: start.addingTimeInterval(20))  // every one but the last answer came
    phone.sync.rejoin(phone.diary)
    let kept = phone.diary
    #expect(try await phone.meet(at: start.addingTimeInterval(30)))
    #expect(phone.diary == kept && kept[today].meals.count == 2)
    var other = Phone(account)
    try await other.meet(at: start.addingTimeInterval(40))
    #expect(other.diary.days == kept.days)
}

@Test func offlineChangesWaitAndSurviveARestart() async throws {
    let account = Account()
    var phone = Phone(account)
    try await phone.meet(at: start)
    await account.setOnline(false)
    phone.change(at: start.addingTimeInterval(1)) { $0.log(meal("Soup")) }
    await #expect(throws: ModelError.self) { try await phone.meet(at: start.addingTimeInterval(2)) }
    phone.sync = try JSONDecoder().decode(DiarySync.self, from: JSONEncoder().encode(phone.sync))
    #expect(phone.sync.waiting.count == 1)
    await account.setOnline(true)
    try await phone.meet(at: start.addingTimeInterval(3))
    var other = Phone(account)
    try await other.meet(at: start.addingTimeInterval(4))
    #expect(other.diary[today].meals.first?.meal.title == "Soup")
}

@Test func aChangeDuringTheUploadIsSentAfterwards() {
    var phone = Phone(Account())
    let soup = meal("Soup")
    phone.change(at: start) { $0.log(soup) }
    let sent = phone.sync.outgoing(phone.diary)
    phone.change(at: start) { $0.remove(mealId: soup.id) }  // the same moment
    phone.sync.sent(sent)
    let next = phone.sync.outgoing(phone.diary)
    #expect(next.map(\.id.key) == [soup.id.uuidString] && next[0].json == nil && next[0].date > start)
}

@Test(arguments: [-5.0, 5]) func aWrongClockHidesNoLaterChange(hours: Double) async throws {
    let account = Account(), soup = meal("Soup"), wrong = start.addingTimeInterval(hours * 3600)
    var first = Phone(account), second = Phone(account)
    first.change(at: wrong) { $0.log(soup) }
    try await first.meet(at: wrong)
    try await second.meet(at: start.addingTimeInterval(10))
    var large = soup
    large.meal.servings = 2
    second.change(at: start.addingTimeInterval(20)) { $0.log(large) }
    try await second.meet(at: start.addingTimeInterval(21))
    try await first.meet(at: wrong.addingTimeInterval(30))
    #expect(first.diary.meal(soup.id)?.meal.servings == 2)
    first.change(at: wrong.addingTimeInterval(40)) { $0.remove(mealId: soup.id) }
    try await first.meet(at: wrong.addingTimeInterval(41))
    try await second.meet(at: start.addingTimeInterval(50))
    #expect(second.diary.meal(soup.id) == nil)
}

@Test func aClockSetRightHoldsNothingUp() async throws {
    var phone = Phone(Account())
    phone.change(at: start.addingTimeInterval(30 * 86_400)) { $0.log(meal("Soup")) }
    #expect(phone.sync.apply([], cursor: 0, to: &phone.diary, now: start, today: today))
    #expect(phone.sync.outgoing(phone.diary).map(\.date) == [start])  // the account takes no time more than a day ahead
}

@Test func aPhoneAtItsFirstQuestionsEmptiesNoOther() async throws {
    let account = Account()
    var fresh = Phone(account), old = Phone(account, try fullDiary())
    try await fresh.meet(at: start)
    let kept = old.diary
    try await old.meet(at: start.addingTimeInterval(10))
    #expect(old.diary == kept)
    try await fresh.meet(at: start.addingTimeInterval(20))
    #expect(fresh.diary.about.settings.hasStarted && fresh.diary.about.profile == kept.about.profile)
}

@Test func everyDayKeepsItsPlan() async throws {
    let account = Account(), run = Exercise(date: start.addingTimeInterval(-9 * 86_400), activity: .run, effort: .high, minutes: 30, weightKg: 66)
    var first = Phone(account, try fullDiary())
    let plan = first.diary.about.plan!
    func with(_ kcal: Int) -> GoalPlan {
        var other = plan
        other.kcal = kcal
        return other
    }
    // A phone that reads between two uploads.
    var second = Phone(account)
    #expect(first.sync.apply([], cursor: 0, to: &first.diary, now: start, today: today))
    while !first.sync.waiting.isEmpty {
        let changes = first.sync.outgoing(first.diary, limit: 1)
        try await first.cloud.push(changes)
        first.sync.sent(changes)
        try await second.meet(at: start)
    }
    #expect(second.diary.days == first.diary.days)
    // The run comes back from the account after the plan changed.
    first.change(at: start.addingTimeInterval(1)) { $0.log(run, on: today.adding(-9)) }
    try await first.meet(at: start.addingTimeInterval(2))
    first.change(at: start.addingTimeInterval(3)) { $0.setPlan(with(1500), profile: nil, today: today) }
    try await first.meet(at: start.addingTimeInterval(4))
    #expect(first.diary.plan(on: today.adding(-9)) == plan)
    // A phone with a diary of its own joins, with another plan.
    var own = Diary()
    own.setPlan(with(2500), profile: nil, today: today.adding(-30))
    own.log(meal("Mine", days: -20))
    var third = Phone(account, own)
    try await third.meet(at: start.addingTimeInterval(5))
    try await first.meet(at: start.addingTimeInterval(6))
    for phone in [first, third] {
        #expect(phone.diary.plan(on: today.adding(-20))?.kcal == 2500 && phone.diary.plan(on: today.adding(-9)) == plan && phone.diary.about.plan?.kcal == 1500)
    }
}

@Test func theLaterWeighInOfADayStands() async throws {
    let account = Account()
    var first = Phone(account), second = Phone(account)
    first.change(at: start) { $0.log(WeightEntry(date: start, kg: 80, calendar: calendar)) }
    second.change(at: start.addingTimeInterval(600)) { $0.log(WeightEntry(date: start.addingTimeInterval(600), kg: 79, calendar: calendar)) }
    for later in 1...2 {
        try await first.meet(at: start.addingTimeInterval(600 + Double(later)))
        try await second.meet(at: start.addingTimeInterval(700 + Double(later)))
    }
    #expect(first.diary.about.weights.map(\.kg) == [79] && second.diary.about.weights.map(\.kg) == [79])
    #expect(await account.live == 1)
}

@Test func whatOnePhoneReachedOrDeletedHoldsOnAll() async throws {
    let account = Account(), workout = UUID()
    var phones = [Phone(account, try fullDiary()), Phone(account), Phone(account)]
    for index in 0..<2 { try await phones[index].meet(at: start) }
    // Both also change a setting, so only one of these can win.
    phones[0].change(at: start.addingTimeInterval(1)) { ($0.about.deletedIds, $0.about.settings.units) = ([workout], .us) }
    phones[1].change(at: start.addingTimeInterval(2)) { ($0.about.milestones, $0.about.settings.rollsOver) = (["meals1", "meals10"], true) }
    for index in [0, 1, 0, 2] { try await phones[index].meet(at: start.addingTimeInterval(5)) }
    for phone in phones { #expect(phone.diary.about.deletedIds == [workout] && phone.diary.about.milestones == ["meals1", "meals10"]) }
}

@Test func onlyItsOwnAccountEverGetsADiary() async throws {
    let account = Account(), token = "e30.\(Data(#"{"exp":9999999999,"sub":"bob"}"#.utf8).base64EncodedString()).c2ln"
    let cloud = DiaryCloud(accounts: TransbayAccounts(address: URL(string: "https://accounts.example.com")!, transport: account), accountId: "ann") { token }
    await #expect(throws: TransbayAccounts.Failure.signedOut) { try await cloud.push([.init(id: .init(collection: "meals", key: "a"), json: Data("{}".utf8), date: start)]) }
    #expect(await account.pushes == 0)
}

@Test func aZeroCharacterHoldsNothingUp() async throws {
    let account = Account()
    var phone = Phone(account)
    phone.change(at: start) { $0.log(meal("Cr\0\0eme \\\0 \\u0000")) }
    try await phone.meet(at: start)
    #expect(try await phone.cloud.pull(since: 0).changes.compactMap(\.json).allSatisfy { !String(decoding: $0, as: UTF8.self).contains("Cr\\u0000") })
    try await phone.meet(at: start.addingTimeInterval(1))
    #expect(phone.diary[today].meals.map(\.meal.title) == ["Creme \\ \\u0000"])
}

@Test func whatWaitsIsNeverForgottenOnDisk() throws {
    let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent("sync.json")
    let store = try DiaryStore(folder: folder), diary = try fullDiary()
    #expect(store.loadSync(for: diary) == nil)
    var sync = DiarySync(joining: diary, accountId: "ann"), copy = diary
    #expect(sync.apply([], cursor: 7, to: &copy, now: start, today: today))
    try store.save(sync)
    #expect(store.loadSync(for: diary) == sync)
    // No room for the whole list, as on a full phone. An old one must not stay in its place.
    try FileManager.default.removeItem(at: file)
    try FileManager.default.createDirectory(at: file.appendingPathComponent("full"), withIntermediateDirectories: true)
    try store.save(sync)
    #expect(store.loadSync(for: diary) == DiarySync(joining: diary, accountId: "ann"))
    try store.save(nil as DiarySync?)
    #expect(store.loadSync(for: diary) == nil)
}

@Test func savingIsOnUnlessTurnedOff() throws {
    #expect(Settings().savesToAccount)
    #expect(try JSONDecoder().decode(Settings.self, from: Data(#"{"rollsOver":true}"#.utf8)).savesToAccount)
    #expect(try !JSONDecoder().decode(Settings.self, from: Data(#"{"savesToAccount":false}"#.utf8)).savesToAccount)
}

/// Runs against a real accounts service: `TARE_ACCOUNTS_URL` and `TARE_ACCOUNTS_TOKEN`.
@Test(.enabled(if: ProcessInfo.processInfo.environment["TARE_ACCOUNTS_URL"] != nil))
func theRealServiceKeepsTheDiary() async throws {
    let environment = ProcessInfo.processInfo.environment
    func phone(_ diary: Diary = Diary()) -> Phone {
        Phone(URLSessionTransport(), diary, address: environment["TARE_ACCOUNTS_URL"]!, token: environment["TARE_ACCOUNTS_TOKEN"]!)
    }
    let now = Date()
    var diary = try fullDiary()
    for index in 0..<700 { diary.log(meal("Meal \(index)", days: -index)) }
    var first = phone(diary), second = phone()
    try await first.meet(at: now)
    try await second.meet(at: now)
    #expect(second.diary.days == first.diary.days && second.diary.about.plan == first.diary.about.plan)
    second.change(at: now.addingTimeInterval(1)) { $0.remove(mealId: diary[today].meals[0].id) }
    try await second.meet(at: now.addingTimeInterval(1))
    try await first.meet(at: now.addingTimeInterval(1))
    #expect(second.diary.days == first.diary.days)
    try await first.cloud.deleteAll(now: now.addingTimeInterval(2))
    #expect(try await second.meet(at: now.addingTimeInterval(3)) == false)
    #expect(try await first.cloud.pull(since: 0).changes.filter { $0.json != nil }.count == 1)
}
