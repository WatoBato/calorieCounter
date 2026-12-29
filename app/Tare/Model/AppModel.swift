import CalorieCore
import Network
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

    var tab = AppTab.today {
        // Only Today shows which day it is on, so elsewhere new things go on today.
        didSet { if tab != .today { shownDay = today } }
    }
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
    /// Goes on with the queue when a pause ends while the app is open.
    @ObservationIgnored private var alarm: Task<Void, Never>?
    @ObservationIgnored private let network = NWPathMonitor()
    @ObservationIgnored private var isOnline = true
    /// What the user's account still has to hear, also while signed out. Nil without an account, and when the user turned saving off.
    @ObservationIgnored private var sync: DiarySync?
    @ObservationIgnored private var syncer: Task<Void, Never>?
    @ObservationIgnored private var needsSync = false
    private(set) var isDeletingCopy = false
    /// When the account last had everything.
    private(set) var savedAt: Date?
    /// Why the diary could not be saved in the account, for the user.
    private(set) var accountProblem: String?
    @ObservationIgnored private let thumbnails = NSCache<NSString, UIImage>()
    /// Set when the diary on disk could not be read. Nothing is saved then, so nothing is lost.
    private(set) var loadProblem: String?

    /// Reads `today` too, so that views that use it look again when the day turns.
    var now: Date {
        _ = today
        return clock()
    }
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
        // iOS keeps the Keychain when an app is deleted. A new install starts without the old keys.
        if !FileManager.default.fileExists(atPath: folder.appending(path: "about.json").path) { secrets.deleteAll() }
        let session = secrets.session
        username = session?.username
        signIn = SignIn(accounts: accounts, session: session) { secrets.session = $0 }
        load()
        network.pathUpdateHandler = { path in
            let isOnline = path.status == .satisfied
            Task { @MainActor in self.networkChanged(isOnline: isOnline) }
        }
        network.start(queue: .main)
    }

    private func load() {
        do { (diary, queue, loadProblem) = (try store.load(), try store.loadQueue(), nil) } catch {
            loadProblem = String(localized: "Your diary could not be opened. Nothing was changed. Close the app and try again.")
        }
        guard loadProblem == nil, settings.savesToAccount else { return }
        sync = store.loadSync(for: diary) ?? secrets.session.map { DiarySync(joining: diary, accountId: $0.accountId) }
    }

    // MARK: Changing the diary

    /// The one way to change the diary: it saves, and tells the widgets. False when nothing could be saved; the user then hears why.
    @discardableResult
    func change(_ edit: (inout Diary) -> Void) -> Bool {
        guard loadProblem == nil else {
            notice = loadProblem
            return false
        }
        let old = diary
        edit(&diary)
        guard diary != old else { return true }
        // Before the diary: a change noted twice does no harm, and one not noted would never reach the account.
        keepSync { $0.note(old, diary, at: now) }
        do { try store.save(diary, replacing: old) } catch {
            diary = old
            notice = String(localized: "That could not be saved. Your phone may be out of space.")
            return false
        }
        publish()
        syncSoon()
        return true
    }

    @discardableResult
    func changeSettings(_ edit: (inout Settings) -> Void) -> Bool { change { edit(&$0.about.settings) } }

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

    /// Adds a meal, or saves the changes to one. False when it could not be saved.
    @discardableResult
    func log(_ meal: LoggedMeal, photo: Data? = nil) -> Bool {
        var meal = meal
        if let photo { meal.photo = (try? store.savePhoto(photo)) ?? meal.photo }
        guard change({ $0.log(meal) }) else { return false }
        celebrate()
        if settings.usesHealth { Task { await health.save(meal) } }
        return true
    }

    func log(_ draft: Draft) { log(draft.meal, photo: draft.photo) }

    /// Logs a copy now.
    func logAgain(_ meal: MealAnalysis, origin: LoggedMeal.Origin, photo: String?) { log(newMeal(meal, origin: origin, photo: photo)) }

    /// Puts a copy on another day, at the same time of day.
    func copy(_ meal: LoggedMeal, to day: Day) {
        let date = calendar.date(byAdding: .day, value: day.number - Day(meal.date, calendar: calendar).number, to: meal.date) ?? day.noon(in: calendar)
        log(LoggedMeal(date: date, day: day, calendar: calendar, origin: meal.origin, meal: meal.meal, photo: meal.photo, request: meal.request))
    }

    func delete(_ meal: LoggedMeal) {
        if let waiting = queue.meals.first(where: { $0.id == meal.id }) { drop(waiting) }
        if change({ $0.remove(mealId: meal.id) }) { Task { await health.remove(mealId: meal.id) } }
    }

    func delete(_ exercise: Exercise) {
        change {
            $0.remove(exerciseId: exercise.id)
            $0.about.deletedIds.insert(exercise.id)
        }
    }

    func delete(_ weight: WeightEntry) {
        let isGone = change { diary in
            diary.about.weights.removeAll { $0.id == weight.id }
            diary.about.deletedIds.insert(weight.id)
        }
        if isGone { Task { await health.remove(weightId: weight.id) } }
    }

    /// Takes back the last drink of a day.
    func removeLastWater(on day: Day) {
        guard let drink = diary[day].water.last else { return }
        if change({ $0.removeLastWater(on: day) }) { Task { await health.remove(waterId: drink.id) } }
    }

    func log(_ exercise: Exercise) {
        let day = Day(exercise.date, calendar: calendar)
        change { $0.log(exercise, on: day) }
    }

    func log(water ml: Double) {
        let drink = Water(date: logDate, ml: ml, calendar: calendar)
        guard change({ $0.log(drink) }) else { return }
        celebrate()
        if settings.usesHealth { Task { await health.save(drink) } }
    }

    func log(weightKg kg: Double) {
        let date = logDate
        // One weigh-in a day: a second one takes the place of the first, in Apple Health too.
        let earlier = diary.about.weights.first { $0.day == Day(date, calendar: calendar) }
        let entry = WeightEntry(id: earlier?.id ?? UUID(), date: date, kg: kg, calendar: calendar)
        guard change({ $0.log(entry) }) else { return }
        celebrate()
        if settings.usesHealth { Task { await health.save(entry) } }
    }

    func addBodyPhoto(_ picture: Data) {
        guard let name = try? store.savePhoto(picture) else {
            notice = String(localized: "That photo could not be saved. Your phone may be out of space.")
            return
        }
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
    func count(_ request: MealRequest) {
        let id = UUID()
        if let picture = request.photos.first?.data { _ = try? store.savePhoto(picture, name: Self.photoName(id)) }
        changeQueue { $0.add(request, at: logDate, calendar: calendar, id: id) }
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
        changeQueue { $0.add(request, at: meal.date, calendar: calendar, id: meal.id, modifies: Modification(meal: meal.meal, words: words)) }
        run()
    }

    func drop(_ meal: QueuedMeal) {
        changeQueue { $0.remove(meal.id, wasCounted: false) }
        discard(meal.relayId)
        planAhead()
    }

    /// Deletes a meal from the relay.
    private func discard(_ relayId: String?) {
        if let relayId, let client = routineClient { Task { await client.discard(relayId) } }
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
        queue.meals.filter { $0.day == day && $0.modifies == nil }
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
    var hasProvider: Bool { settings.provider.map { state(of: $0) == .connected } ?? false }

    func state(of provider: Settings.Provider) -> ProviderState {
        _ = keyChanges
        switch provider {
        case .routine:
            guard secrets.routine != nil, secrets.relay != nil else { return .notSetUp }
            return username == nil ? .signedOut : .connected
        case .apiKey: return secrets.apiKey == nil ? .notSetUp : .connected
        case .ownServer: return secrets.ownServer == nil ? .notSetUp : .connected
        }
    }

    private func changeQueue(_ edit: (inout MealQueue) -> Void) {
        var next = queue
        edit(&next)
        guard loadProblem == nil, next != queue else { return }
        queue = next
        do { try store.save(queue) } catch { notice = String(localized: "That meal could not be saved. Your phone may be out of space.") }
    }

    /// Works through the queue until nothing is left to do now. Safe to call at any time.
    func run() {
        guard runner == nil, !queue.meals.isEmpty else { return }
        let background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.runner?.cancel() }
        runner = Task {
            await work()
            runner = nil
            planAhead()
            // Cancelled in the background, it waits for the app to open. Cancelled in the open app, it starts afresh with the new provider.
            let goesOn = !Task.isCancelled || UIApplication.shared.applicationState == .active
            if goesOn, queue.next(at: now) != nil || !queue.inHand.isEmpty { run() }
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    /// Sees to it that the queue goes on when its pause ends, with the app open or closed, and that the user hears of it.
    private func planAhead() {
        Background.scheduleNext(queue)
        Notices.limitResets(at: queue.limitResets)
        alarm?.cancel()
        guard let wait = queue.pausedUntil?.timeIntervalSince(now), wait > 0 else { return }
        alarm = Task {
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { run() }
        }
    }

    /// Tries again now what failed for want of a network.
    private func goOn() {
        changeQueue { $0.goOn() }
        run()
    }

    private func networkChanged(isOnline: Bool) {
        let isBack = isOnline && !self.isOnline
        self.isOnline = isOnline
        if isBack {
            goOn()
            syncSoon()
        }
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
            } else {
                return
            }
        }
    }

    private func step(_ meal: QueuedMeal) async {
        var meal = meal
        // The user may have changed the meal since they asked for the correction.
        if let logged = diary.meal(meal.id) { meal.modifies?.meal = logged.meal }
        do {
            guard let counter else { throw ModelError.missingKey }
            let outcome = try await counter.work(on: meal, now: now)
            // It may have been deleted, or corrected in other words, while we waited.
            let isWanted = queue.meals.contains { $0.id == meal.id && $0.modifies?.words == meal.modifies?.words }
            switch outcome {
            case .counted(let analysis): if isWanted { finish(meal, analysis) }
            case .working(let id):
                if isWanted, settings.provider == .routine { changeQueue { $0.start(meal.id, relayId: id, at: now) } } else { discard(id) }
            }
        } catch TransbayAccounts.Failure.signedOut {
            username = nil
            changeQueue { $0.fail(meal.id, with: ModelError.server(status: 401, message: "Sign in to Transbay again, in AI Provider."), at: now) }
        } catch {
            // Stopped, not failed: the meal keeps its place.
            guard !Task.isCancelled else { return }
            changeQueue { $0.fail(meal.id, with: error, at: now, waitsForReset: settings.waitsForReset) }
        }
    }

    private func finish(_ meal: QueuedMeal, _ analysis: MealAnalysis) {
        var logged = diary.meal(meal.id) ?? LoggedMeal(
            id: meal.id, date: meal.loggedAt, day: meal.day, calendar: calendar, origin: meal.request.photos.isEmpty ? .describe : .photo,
            meal: analysis, photo: meal.request.photos.isEmpty ? nil : Self.photoName(meal.id), request: meal.request)
        var analysis = analysis
        // The user may have changed these while the AI worked.
        if meal.modifies != nil { (analysis.servings, analysis.shareEaten) = (logged.meal.servings, logged.meal.shareEaten) }
        logged.meal = analysis
        guard log(logged) else {
            let problem = String(localized: "This meal could not be saved. Your phone may be out of space.")
            return changeQueue { $0.fail(meal.id, with: ModelError.server(status: 0, message: problem), at: now) }
        }
        changeQueue { $0.remove(meal.id, wasCounted: true) }
        discard(meal.relayId)
        if UIApplication.shared.applicationState != .active { Notices.counted(logged) }
    }

    // MARK: The account

    func signedIn(_ session: AccountSession) async {
        // One account's diary must not end up in another, unless the user turns that on by hand.
        if let sync, sync.accountId != session.accountId { stopSaving() }
        await signIn.set(session)
        username = session.username
        if settings.savesToAccount { startSaving() }
        retry()
        syncSoon()
    }

    /// Changes go on being noted, for the next sign-in to the same account.
    func signOut() async {
        syncer?.cancel()
        (username, savedAt, accountProblem) = (nil, nil, nil)
        await signIn.signOut()
    }

    /// Call after a key, a routine or a provider changed, so that views look again and waiting meals go on.
    func providerChanged(to provider: Settings.Provider) {
        keyChanges += 1
        changeSettings { $0.provider = provider }
        if settings.provider != .routine {
            for meal in queue.meals { discard(meal.relayId) }
            changeQueue { $0.takeBack() }
        }
        // It may be busy with the old key. It starts again by itself.
        runner?.cancel()
        retry()
    }

    // MARK: The copy in the account

    /// The user's account has a copy of the diary, as far as this phone knows.
    var hasCopy: Bool { sync != nil }

    /// Joins the diary on this phone with the one in the account, and keeps both the same from now on.
    func startSaving() {
        guard sync == nil, changeSettings({ $0.savesToAccount = true }) else { return }
        sync = DiarySync(joining: diary, accountId: secrets.session?.accountId)
        keepSync { _ in }
        syncSoon()
    }

    /// The copy stays in the account.
    func stopSaving() {
        // On a full phone it goes on as it was, because the setting would come back after a restart.
        guard sync != nil, changeSettings({ $0.savesToAccount = false }) else { return }
        syncer?.cancel()
        (sync, savedAt, accountProblem) = (nil, nil, nil)
        try? store.save(nil as DiarySync?)
    }

    /// False when the copy could not be deleted. The user then hears why, and saving goes on.
    func deleteCopy() async -> Bool {
        guard !isDeletingCopy else { return false }
        isDeletingCopy = true
        // An upload on its way must not land after the delete.
        syncer?.cancel()
        await syncer?.value
        var isDeleted = true
        do {
            let (changes, cursor) = try await cloud.pull(since: sync?.cursor ?? 0)
            // Unless another phone deleted it already.
            if takeOver(changes, cursor: cursor) || sync != nil {
                // Should the delete stop half way, the phone and the account join afresh.
                keepSync { $0.rejoin(diary) }
                try await cloud.deleteAll(now: now)
            }
        } catch {
            isDeleted = false
            if case TransbayAccounts.Failure.signedOut = error { username = nil }
            notice = username == nil
                ? String(localized: "Sign in to your Transbay account again to delete the copy in it.")
                : String(localized: "The copy in your account could not be deleted. Check your connection and try again.")
        }
        isDeletingCopy = false
        if isDeleted { stopSaving() } else { syncSoon() }
        return isDeleted
    }

    private var cloud: DiaryCloud { DiaryCloud(accounts: accounts, accountId: sync?.accountId) { [signIn] in try await signIn.accessToken() } }

    private func keepSync(_ edit: (inout DiarySync) -> Void) {
        guard var next = sync else { return }
        edit(&next)
        sync = next
        try? store.save(next)
    }

    private func syncSoon() {
        needsSync = true
        guard syncer == nil, sync != nil, username != nil, !isDeletingCopy else { return }
        // Goes on for a moment when the user leaves the app right after logging.
        let background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.syncer?.cancel() }
        syncer = Task {
            while needsSync, !Task.isCancelled {
                // Gathers quick changes into one.
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { break }
                needsSync = false
                await syncNow()
            }
            syncer = nil
            // Stopped, and wanted again since. In the background it waits for the app to open.
            if needsSync, !Task.isCancelled || UIApplication.shared.applicationState == .active { syncSoon() }
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    private func syncNow() async {
        guard let cursor = sync?.cursor else { return }
        do {
            let (changes, next) = try await cloud.pull(since: cursor)
            guard !Task.isCancelled, takeOver(changes, cursor: next) else { return }
            while let outgoing = sync?.outgoing(diary), !outgoing.isEmpty {
                try await cloud.push(outgoing)
                guard !Task.isCancelled else { return }
                keepSync { $0.sent(outgoing) }
            }
            (savedAt, accountProblem) = (now, nil)
        } catch TransbayAccounts.Failure.signedOut where !Task.isCancelled {
            (username, accountProblem) = (nil, nil)
        } catch TransbayAccounts.Failure.refused("invalid updatedAt") {
            accountProblem = String(localized: "Your phone's clock is more than a day ahead. Set it right in the Settings app.")
        } catch {
            if !Task.isCancelled { accountProblem = plainText(error) }
        }
    }

    /// Puts what came from the account into the diary.
    private func takeOver(_ changes: [DiarySync.Change], cursor: Int) -> Bool {
        guard loadProblem == nil, var next = sync else { return false }
        let old = diary
        guard next.apply(changes, cursor: cursor, to: &diary, now: now, today: today) else {
            stopSaving()
            notice = String(localized: "The copy in your account was deleted on another phone. This phone keeps its diary, and no longer saves there.")
            return false
        }
        do { try store.save(diary, replacing: old) } catch {
            diary = old
            accountProblem = String(localized: "Your phone may be out of space.")
            return false
        }
        keepSync { $0 = next }
        if diary != old { publish() }
        // Deleted on another phone while the AI still had a correction to make here.
        for meal in queue.meals where old.meal(meal.id) != nil && diary.meal(meal.id) == nil { drop(meal) }
        return true
    }

    // MARK: Around the app

    /// Call when the app comes to the front, and when the day turns.
    func wake() {
        if loadProblem != nil { load() }
        let turned = Day(now, calendar: calendar)
        // A new day opens on itself, so that no meal lands on a day the user looked at yesterday.
        if turned != today { (today, shownDay) = (turned, turned) }
        guard loadProblem == nil else { return }
        publish()
        goOn()
        syncSoon()
        Task { await readHealth() }
        let waiting = queue.meals.map { Self.photoName($0.id) }
        Task.detached(priority: .background) { [store, diary] in store.removeUnusedPhotos(diary, waiting: waiting) }
    }

    func open(_ link: DeepLink) {
        guard settings.hasStarted else { return }
        path[.today] = []
        tab = .today
        shownDay = today
        showsMenu = false
        switch link {
        case .today: break
        case .camera: (panel, cover) = (nil, .camera(.photo))
        case .barcode: (panel, cover) = (nil, .camera(.barcode))
        case .search: (panel, cover) = (nil, .search(.recent))
        case .water: (cover, panel) = (nil, .water)
        }
    }

    private func readHealth() async {
        guard settings.usesHealth else { return }
        // Yesterday went on after the app was last open.
        for day in [today.adding(-1), today] {
            let steps = await health.steps(on: day, calendar: calendar)
            let workouts = await health.workouts(on: day, calendar: calendar)
            // Turned off, or everything deleted, while we waited.
            guard settings.usesHealth else { return }
            change { diary in
                if let steps { diary.setSteps(steps, on: day) }
                for workout in workouts where !diary.about.deletedIds.contains(workout.id) {
                    // It stays on the day it was first logged on, also after a change of time zone.
                    let home = diary.days.first { $0.value.exercises.contains { $0.id == workout.id } }?.key ?? day
                    if !diary[home].exercises.contains(workout) { diary.log(workout, on: home) }
                }
            }
        }
        let weight = await health.latestWeight(calendar: calendar)
        guard settings.usesHealth, let weight else { return }
        change { diary in
            if !diary.about.weights.contains(where: { $0.day >= weight.day || $0.id == weight.id }), !diary.about.deletedIds.contains(weight.id) { diary.log(weight) }
        }
    }

    /// Today's numbers, and those of the days ahead for when the app does not run. A streak can outlive its last day by three at most.
    private var snapshot: DaySnapshot {
        let (logged, onGoal) = (diary.loggedDays, diary.daysOnGoal(calendar: calendar))
        func part(_ progress: DayBudget.Progress) -> DaySnapshot.Part { .init(eaten: progress.eaten, goal: progress.goal) }
        func numbers(on day: Day) -> DaySnapshot {
            guard let budget = diary.budget(on: day, calendar: calendar) else { return DaySnapshot(day: day) }
            func streak(_ days: Set<Day>) -> Int { StreakTracker(loggedDays: days, now: day.noon(in: calendar), calendar: calendar).current }
            return DaySnapshot(
                day: day, calories: part(budget.calories), protein: part(budget.protein), carbs: part(budget.carbs), fat: part(budget.fat),
                loggingStreak: streak(logged), goalStreak: streak(onGoal))
        }
        var snapshot = numbers(on: today)
        snapshot.ahead = (1...4).map { numbers(on: today.adding($0)) }
        return snapshot
    }

    private func publish() {
        let snapshot = snapshot
        SharedFolder.write(snapshot)
        DayActivity.update(snapshot, isOn: settings.showsLiveActivity)
        Notices.setReminders(settings)
    }

    #if DEBUG
    func addWaitingMeal(now: Date) {
        let picture = Bundle.main.url(forResource: "ramen", withExtension: "jpg").flatMap { try? Data(contentsOf: $0) } ?? Data()
        let meal = queue.add(MealRequest(photos: [MealPhoto(data: picture, mediaType: .jpeg)], note: "Ramen"), at: now)
        _ = try? store.savePhoto(picture, name: Self.photoName(meal.id))
        queue.fail(meal.id, with: ModelError.rateLimited(retryAfter: 3 * 3600), at: now)
    }
    #endif

    /// Deletes everything the app keeps: on this phone, its keys, the copy in the account, what it saved to Apple Health, and meals on the relay.
    func deleteEverything() async {
        // First, because it needs the network and the sign-in. While signed out the copy stays, as the question says.
        if hasCopy, username != nil, await !deleteCopy() { return }
        // Still there while signed out, and when the phone is too full to save a setting.
        (sync, savedAt, accountProblem) = (nil, nil, nil)
        let (client, onRelay) = (routineClient, queue.meals.compactMap(\.relayId))
        do { try store.deleteAll() } catch {
            notice = String(localized: "Not everything could be deleted. Try again.")
            return
        }
        runner?.cancel()
        secrets.deleteAll()
        thumbnails.removeAllObjects()
        (diary, queue, freshMilestones) = (Diary(), MealQueue(), [])
        (tab, path, shownDay) = (.today, [:], today)
        username = nil
        publish()
        planAhead()
        Notices.clear()
        await health.removeAll()
        // Last, because these may wait for the network. The relay asks for the sign-in, so it goes first. The user may be signed in again by then.
        for id in onRelay { await client?.discard(id) }
        if username == nil { await signIn.signOut() }
    }
}
