import CalorieCore
import SwiftUI
import UIKit

/// Holds the diary and does everything that changes it. Views read from it and call it; they never write files.
@Observable
final class AppModel {
    private(set) var diary = Diary()
    /// Meals the AI has not counted yet.
    private(set) var queue = MealQueue()
    /// The day that is now, in the phone's time zone.
    private(set) var today: Day
    /// The day that Today shows. New meals go on this day.
    var shownDay: Day

    var tab = AppTab.today
    var path: [AppTab: [Route]] = [:]
    var cover: Cover?
    var panel: Panel?
    var showsMenu = false
    /// A short message for the user, shown as an alert.
    var notice: String?
    /// Milestones reached just now, for a small celebration.
    var freshMilestones: [Milestone] = []
    private(set) var username: String?

    let calendar = Calendar.autoupdatingCurrent
    let secrets: Secrets
    @ObservationIgnored let signIn: SignIn
    @ObservationIgnored let accounts: TransbayAccounts
    @ObservationIgnored let health = Health()
    @ObservationIgnored private let store: DiaryStore
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var runner: Task<Void, Never>?
    @ObservationIgnored private let thumbnails = NSCache<NSString, UIImage>()
    /// Set when the diary on disk could not be read. Nothing is saved then, so nothing is lost.
    private(set) var loadProblem: String?

    var now: Date { clock() }
    var settings: Settings { diary.about.settings }
    var plan: GoalPlan? { diary.plan(on: shownDay) }

    init(folder: URL, secrets: Secrets = Secrets(), clock: @escaping () -> Date = { Date() }) {
        self.secrets = secrets
        self.clock = clock
        today = Day(clock(), calendar: .autoupdatingCurrent)
        shownDay = Day(clock(), calendar: .autoupdatingCurrent)
        // Only an unwritable phone could fail here, and then no app would run.
        store = try! DiaryStore(folder: folder)
        accounts = TransbayAccounts(address: AppConfig.accounts)
        let session = secrets.session
        username = session?.username
        signIn = SignIn(accounts: accounts, session: session) { secrets.session = $0 }
        do { diary = try store.load() } catch { loadProblem = "Your diary could not be opened. Nothing was changed. Close the app and try again." }
        queue = store.loadQueue()
    }

    // MARK: Changing the diary

    /// The one way to change the diary: it saves, and tells the widgets.
    func change(_ edit: (inout Diary) -> Void) {
        guard loadProblem == nil else {
            notice = loadProblem
            return
        }
        let old = diary
        edit(&diary)
        guard diary != old else { return }
        do { try store.save(diary, replacing: old) } catch {
            diary = old
            notice = "That could not be saved. Your phone may be out of space."
            return
        }
        publish()
    }

    func changeSettings(_ edit: (inout Settings) -> Void) { change { edit(&$0.about.settings) } }

    /// A setting as a binding, for toggles and pickers: `model.setting(\.rollsOver)`.
    func setting<Value>(_ path: WritableKeyPath<Settings, Value>) -> Binding<Value> {
        Binding { self.settings[keyPath: path] } set: { value in self.changeSettings { $0[keyPath: path] = value } }
    }

    /// Now, or the same time of day on the day that Today shows.
    var logDate: Date {
        shownDay == today ? now : calendar.date(byAdding: .day, value: shownDay.number - today.number, to: now) ?? shownDay.noon(in: calendar)
    }

    /// A meal for the diary at the time of logging. Pass it to `log`, or show it first as a `Draft`.
    func newMeal(_ meal: MealAnalysis, origin: LoggedMeal.Origin, photo: String? = nil, request: MealRequest? = nil) -> LoggedMeal {
        LoggedMeal(date: logDate, calendar: calendar, origin: origin, meal: meal, photo: photo, request: request)
    }

    /// Adds a meal, or saves the changes to one.
    func log(_ meal: LoggedMeal, photo: Data? = nil) {
        var meal = meal
        if let photo { meal.photo = (try? store.savePhoto(photo)) ?? meal.photo }
        change { $0.log(meal) }
        celebrate()
        if settings.usesHealth { Task { await health.save(meal) } }
    }

    func log(_ draft: Draft) { log(draft.meal, photo: draft.photo) }

    /// Logs a copy now.
    func logAgain(_ meal: MealAnalysis, origin: LoggedMeal.Origin, photo: String?) { log(newMeal(meal, origin: origin, photo: photo)) }

    /// Puts a copy on another day, at the same time of day.
    func copy(_ meal: LoggedMeal, to day: Day) {
        let date = calendar.date(byAdding: .day, value: day.number - meal.day.number, to: meal.date) ?? day.noon(in: calendar)
        log(LoggedMeal(date: date, calendar: calendar, origin: meal.origin, meal: meal.meal, photo: meal.photo, request: meal.request))
    }

    func delete(_ meal: LoggedMeal) {
        if let waiting = queue.meals.first(where: { $0.id == meal.id }) { drop(waiting) }
        change { $0.remove(mealId: meal.id) }
        Task { await health.remove(mealId: meal.id) }
    }

    func delete(_ exercise: Exercise) {
        change {
            $0.remove(exerciseId: exercise.id)
            $0.about.deletedIds.insert(exercise.id)
        }
    }

    func delete(_ weight: WeightEntry) {
        change { diary in
            diary.about.weights.removeAll { $0.id == weight.id }
            diary.about.deletedIds.insert(weight.id)
        }
        Task { await health.remove(weightId: weight.id) }
    }

    /// Takes back the last drink of a day.
    func removeLastWater(on day: Day) {
        guard let drink = diary[day].water.last else { return }
        change { $0.removeLastWater(on: day) }
        Task { await health.remove(waterId: drink.id) }
    }

    func log(_ exercise: Exercise) {
        let day = Day(exercise.date, calendar: calendar)
        change { $0.log(exercise, on: day) }
    }

    func log(water ml: Double) {
        let drink = Water(date: logDate, ml: ml, calendar: calendar)
        change { $0.log(drink) }
        celebrate()
        if settings.usesHealth { Task { await health.save(drink) } }
    }

    func log(weightKg kg: Double) {
        let entry = WeightEntry(date: logDate, kg: kg, calendar: calendar)
        change { $0.log(entry) }
        celebrate()
        if settings.usesHealth { Task { await health.save(entry) } }
    }

    func addBodyPhoto(_ picture: Data) {
        guard let name = try? store.savePhoto(picture) else { return }
        change { $0.about.bodyPhotos.append(BodyPhoto(day: today, photo: name)) }
    }

    func isSaved(_ meal: MealAnalysis) -> Bool { diary.about.saved.contains { !$0.isOwn && $0.meal.title == meal.title } }

    /// Saves a meal to log again, or takes it off the list.
    func toggleSaved(_ meal: LoggedMeal) {
        let isSaved = isSaved(meal.meal)
        change { diary in
            if isSaved { diary.about.saved.removeAll { !$0.isOwn && $0.meal.title == meal.meal.title } } else {
                diary.about.saved.insert(SavedFood(meal: meal.meal, photo: meal.photo), at: 0)
            }
        }
    }

    private func celebrate() {
        var fresh: [Milestone] = []
        change { fresh = $0.collectMilestones(now: now, calendar: calendar) }
        freshMilestones += fresh
    }

    // MARK: Photos

    func photo(_ name: String) -> UIImage? { UIImage(contentsOfFile: store.photoFile(name).path) }

    func thumbnail(_ name: String) -> UIImage? {
        if let known = thumbnails.object(forKey: name as NSString) { return known }
        guard let small = photo(name)?.preparingThumbnail(of: CGSize(width: 240, height: 240 * 4 / 3)) else { return nil }
        thumbnails.setObject(small, forKey: name as NSString)
        return small
    }

    // MARK: Counting with AI

    /// Puts a meal in line for the AI and starts on it. It shows on Today at once.
    /// `photo` is the picture to keep in the diary.
    func count(_ request: MealRequest, photo: Data? = nil) {
        let id = UUID()
        if let picture = photo ?? request.photos.first?.data { _ = try? store.savePhoto(picture, name: Self.photoName(id)) }
        changeQueue { $0.add(request, at: logDate, id: id) }
        run()
        // Asks once, now that there is something to tell the user about.
        Task { _ = await Notices.ask() }
    }

    /// Counts a meal again with the user's correction.
    func modify(_ meal: LoggedMeal, words: String) {
        var request = meal.request ?? MealRequest()
        if let picture = meal.photo.flatMap({ try? Data(contentsOf: store.photoFile($0)) }), meal.origin == .photo {
            request.photos = [MealPhoto(data: picture, mediaType: .jpeg)]
        }
        changeQueue { $0.add(request, at: meal.date, id: meal.id, modifies: Modification(meal: meal.meal, words: words)) }
        run()
    }

    func drop(_ meal: QueuedMeal) {
        changeQueue { $0.remove(meal.id, wasCounted: false) }
        if let id = meal.relayId, let client = routineClient { Task { await client.discard(id) } }
        planAhead()
    }

    /// Tries everything in the queue again now.
    func retry() {
        changeQueue { $0.retryAll() }
        run()
    }

    /// The picture of a meal in the queue.
    static func photoName(_ id: UUID) -> String { "\(id.uuidString).jpg" }

    /// Meals in the queue that belong to a day. A meal being modified is not here: it already has its row.
    func waiting(on day: Day) -> [QueuedMeal] {
        queue.meals.filter { Day($0.loggedAt, calendar: calendar) == day && $0.modifies == nil }
    }

    func isBeingModified(_ meal: LoggedMeal) -> Bool { queue.meals.contains { $0.id == meal.id && $0.problem == nil } }

    /// The AI for a quick answer: a label or a workout. Nil with a routine, which is too slow for that.
    var quickClient: (any ModelClient)? {
        switch settings.provider {
        case .apiKey: secrets.apiKey.map { AnthropicClient(apiKey: $0) }
        case .ownServer: ownClient
        case .routine, nil: nil
        }
    }

    private var ownClient: AnthropicClient? {
        guard let address = secrets.ownServer.flatMap(URL.init(string:)) else { return nil }
        return AnthropicClient(apiKey: secrets.ownServerKey ?? "none", address: address)
    }

    private var routineClient: RoutineClient? {
        guard let routine = secrets.routine, let relay = secrets.relay else { return nil }
        return RoutineClient(routine: routine, relay: relay) { [signIn] in try await signIn.accessToken() }
    }

    private var counter: MealCounter? {
        if settings.provider == .routine { return routineClient.map { MealCounter(.routine($0)) } }
        return quickClient.map { MealCounter(.direct(MealAnalyzer(client: $0))) }
    }

    /// Goes up when a key changes: the Keychain does not tell views about it.
    private var keyChanges = 0

    /// True once meals can be counted.
    var hasProvider: Bool {
        _ = keyChanges
        return counter != nil && (settings.provider != .routine || username != nil)
    }

    private func changeQueue(_ edit: (inout MealQueue) -> Void) {
        edit(&queue)
        do { try store.save(queue) } catch { notice = "That meal could not be saved. Your phone may be out of space." }
    }

    /// Works through the queue until nothing is left to do now. Safe to call at any time.
    func run() {
        guard runner == nil, !queue.meals.isEmpty else { return }
        let background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.runner?.cancel() }
        runner = Task {
            await work()
            runner = nil
            planAhead()
            if !Task.isCancelled, queue.next(at: now) != nil { run() }
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    /// Wakes the app, and tells the user, when the queue can go on.
    private func planAhead() {
        Background.scheduleNext(queue)
        Notices.limitResets(at: queue.limitResets)
    }

    /// Waits for `run` to finish, for background tasks. Stops it when the task that waits is cancelled.
    func finishRun() async {
        run()
        await withTaskCancellationHandler { await runner?.value } onCancel: { Task { @MainActor in runner?.cancel() } }
    }

    private func work() async {
        while !Task.isCancelled {
            for meal in queue.inHand { await step(meal) }
            if let next = queue.next(at: now) {
                await step(next)
            } else if !queue.inHand.isEmpty {
                try? await Task.sleep(for: .seconds(4))
            } else if let until = queue.pausedUntil, until > now, until.timeIntervalSince(now) < 120, !queue.isAtLimit {
                try? await Task.sleep(for: .seconds(until.timeIntervalSince(now)))
            } else {
                return
            }
        }
    }

    private func step(_ meal: QueuedMeal) async {
        guard let counter else {
            changeQueue { $0.fail(meal.id, with: ModelError.missingKey, at: now) }
            return
        }
        do {
            let outcome = try await counter.work(on: meal, now: now)
            // Deleted while we waited.
            guard queue.meals.contains(where: { $0.id == meal.id }) else { return }
            switch outcome {
            case .working(let id): changeQueue { $0.start(meal.id, relayId: id, at: now) }
            case .counted(let analysis): finish(meal, analysis)
            }
        } catch is CancellationError {
            // The app went to the background. The meal keeps its place.
        } catch TransbayAccounts.Failure.signedOut {
            username = nil
            changeQueue { $0.fail(meal.id, with: ModelError.server(status: 401, message: "Sign in to Transbay again, in AI Provider."), at: now) }
        } catch {
            guard !Task.isCancelled else { return }
            changeQueue { $0.fail(meal.id, with: error, at: now, waitsForReset: settings.waitsForReset) }
        }
    }

    private func finish(_ meal: QueuedMeal, _ analysis: MealAnalysis) {
        var logged = diary.meal(meal.id) ?? LoggedMeal(
            id: meal.id, date: meal.loggedAt, calendar: calendar, origin: meal.request.photos.isEmpty ? .describe : .photo, meal: analysis,
            photo: meal.request.photos.isEmpty ? nil : Self.photoName(meal.id), request: meal.request)
        logged.meal = analysis
        log(logged)
        changeQueue { $0.remove(meal.id, wasCounted: true) }
        if let id = meal.relayId, let client = routineClient { Task { await client.discard(id) } }
        if UIApplication.shared.applicationState != .active { Notices.counted(logged) }
    }

    // MARK: The account

    func signedIn(_ session: AccountSession) async {
        await signIn.set(session)
        username = session.username
        retry()
    }

    func signOut() async {
        await signIn.signOut()
        username = nil
    }

    /// Call after a key, a routine or a provider changed, so that views look again and waiting meals go on.
    func providerChanged(to provider: Settings.Provider) {
        keyChanges += 1
        changeSettings { $0.provider = provider }
        retry()
    }

    // MARK: Around the app

    /// Call when the app comes to the front, and when the day turns.
    func wake() {
        let turned = Day(now, calendar: calendar)
        if turned != today {
            if shownDay == today { shownDay = turned }
            today = turned
        }
        publish()
        run()
        Task { await readHealth() }
        if loadProblem == nil { store.removeUnusedPhotos(diary, waiting: queue.meals.map { Self.photoName($0.id) }) }
    }

    func open(_ link: DeepLink) {
        guard settings.hasStarted else { return }
        path[.today] = []
        tab = .today
        shownDay = today
        switch link {
        case .today: break
        case .camera: cover = .camera(.photo)
        case .barcode: cover = .camera(.barcode)
        case .search: cover = .search(.recent)
        case .water: panel = .water
        }
    }

    private func readHealth() async {
        guard settings.usesHealth else { return }
        let day = today
        let steps = await health.steps(on: day, calendar: calendar)
        let workouts = await health.workouts(on: day, calendar: calendar)
        let weight = await health.latestWeight(calendar: calendar)
        change { diary in
            if let steps { diary.setSteps(steps, on: day) }
            for workout in workouts where !diary[day].exercises.contains(workout) && !diary.about.deletedIds.contains(workout.id) { diary.log(workout, on: day) }
            if let weight, !diary.about.weights.contains(where: { $0.day >= weight.day }), !diary.about.deletedIds.contains(weight.id) { diary.log(weight) }
        }
    }

    var snapshot: DaySnapshot {
        guard let budget = diary.budget(on: today, calendar: calendar) else { return DaySnapshot(day: today) }
        func part(_ progress: DayBudget.Progress) -> DaySnapshot.Part { .init(eaten: progress.eaten, goal: progress.goal) }
        return DaySnapshot(
            day: today, calories: part(budget.calories), protein: part(budget.protein), carbs: part(budget.carbs), fat: part(budget.fat),
            loggingStreak: diary.loggingStreak(now: now, calendar: calendar).current,
            goalStreak: diary.goalStreak(now: now, calendar: calendar).current)
    }

    private func publish() {
        let snapshot = snapshot
        SharedFolder.write(snapshot)
        DayActivity.update(snapshot, isOn: settings.showsLiveActivity)
        Notices.setReminders(settings, hasLoggedToday: diary[today].hasFood)
    }

    #if DEBUG
    func addWaitingMeal(now: Date) {
        let picture = Bundle.main.url(forResource: "ramen", withExtension: "jpg").flatMap { try? Data(contentsOf: $0) } ?? Data()
        let meal = queue.add(MealRequest(photos: [MealPhoto(data: picture, mediaType: .jpeg)], note: "Ramen"), at: now)
        _ = try? store.savePhoto(picture, name: Self.photoName(meal.id))
        queue.fail(meal.id, with: ModelError.rateLimited(retryAfter: 3 * 3600), at: now)
    }
    #endif

    /// Deletes everything on this phone, keys too.
    func deleteEverything() async {
        runner?.cancel()
        await signOut()
        secrets.deleteAll()
        try? store.deleteAll()
        thumbnails.removeAllObjects()
        diary = Diary()
        queue = MealQueue()
        path = [:]
        tab = .today
        loadProblem = nil
        publish()
        planAhead()
    }
}
