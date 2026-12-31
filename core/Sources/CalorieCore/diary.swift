import Foundation

public typealias Day = StreakTracker.Day

/// One food or meal in the diary.
public struct LoggedMeal: Codable, Equatable, Identifiable, Sendable {
    public enum Origin: String, CaseIterable, Codable, Sendable { case photo, barcode, label, search, describe, saved }

    public let id: UUID
    public var date: Date
    /// The day where the user was, so later travel cannot move the meal.
    public var day: Day
    public var origin: Origin
    public var meal: MealAnalysis
    /// File name in the photos folder.
    public var photo: String?
    /// What the user told the AI, without the photos. Used again when they modify the meal.
    public var request: MealRequest?

    /// Give `day` when it is known. Otherwise it is the day of `date` where the phone is now.
    public init(
        id: UUID = UUID(), date: Date, day: Day? = nil, calendar: Calendar, origin: Origin, meal: MealAnalysis, photo: String? = nil,
        request: MealRequest? = nil
    ) {
        self.id = id
        self.date = date
        self.day = day ?? Day(date, calendar: calendar)
        self.origin = origin
        self.meal = meal
        self.photo = photo
        self.request = request
        self.request?.photos = []
    }
}

/// All that was logged on one day.
public struct DayRecord: Codable, Equatable, Sendable {
    public var meals: [LoggedMeal] = []
    public var exercises: [Exercise] = []
    /// From Apple Health.
    public var steps: Int?
    /// The plan that applied, so a later change of goal does not rewrite this day.
    public var plan: GoalPlan?

    public init() {}

    public var total: Nutrients { meals.reduce(.zero) { $0 + $1.meal.total } }
    public var burnedKcal: Double { exercises.reduce(0) { $0 + $1.kcal } }
    /// Water and black coffee alone don't make a logged day.
    public var hasFood: Bool { total.kcal > 0 }
    var isEmpty: Bool { meals.isEmpty && exercises.isEmpty && steps == nil }
}

/// A meal or food kept to log again.
public struct SavedFood: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var meal: MealAnalysis
    public var photo: String?
    /// True for a food the user typed in, false for a meal they saved.
    public var isOwn: Bool

    public init(id: UUID = UUID(), meal: MealAnalysis, photo: String? = nil, isOwn: Bool = false) {
        self.id = id
        self.meal = meal
        self.photo = photo
        self.isOwn = isOwn
    }
}

/// A picture of the user, to compare over time.
public struct BodyPhoto: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let day: Day
    public let photo: String

    public init(id: UUID = UUID(), day: Day, photo: String) {
        self.id = id
        self.day = day
        self.photo = photo
    }
}

public struct Settings: Codable, Equatable, Sendable {
    public enum Provider: String, CaseIterable, Codable, Sendable { case routine, apiKey, ownServer }
    public enum Units: String, CaseIterable, Codable, Sendable { case metric, us }
    public enum Look: String, CaseIterable, Codable, Sendable { case automatic, light, dark }

    /// Nil until the user has set one up.
    public var provider: Provider?
    public var addsBurned = false
    public var rollsOver = false
    public var waitsForReset = true
    public var usesHealth = false
    /// Keeps a copy of the diary in the user's Transbay account, once signed in.
    public var savesToAccount = true
    public var units = Units.metric
    public var look = Look.automatic
    public var showsLiveActivity = false
    public var remindsMe = false
    /// Minutes after midnight.
    public var reminderTimes = [8 * 60 + 30, 12 * 60 + 30, 19 * 60]
    /// Set once the first-launch screens are done.
    public var hasStarted = false

    public init() {}

    /// Keeps a default for anything an older version did not save.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, _ value: inout Value) {
            if let found = (try? saved.decodeIfPresent(Value.self, forKey: key)) ?? nil { value = found }
        }
        provider = (try? saved.decodeIfPresent(Provider.self, forKey: .provider)) ?? nil
        read(.addsBurned, &addsBurned)
        read(.rollsOver, &rollsOver)
        read(.waitsForReset, &waitsForReset)
        read(.usesHealth, &usesHealth)
        read(.savesToAccount, &savesToAccount)
        read(.units, &units)
        read(.look, &look)
        read(.showsLiveActivity, &showsLiveActivity)
        read(.remindsMe, &remindsMe)
        read(.reminderTimes, &reminderTimes)
        read(.hasStarted, &hasStarted)
    }
}

private protocol Dated {
    var id: UUID { get }
    var date: Date { get }
}

extension LoggedMeal: Dated {}
extension Exercise: Dated {}
extension WeightEntry: Dated {}

/// Everything the user has logged and set. The app holds one and saves it with `DiaryStore`.
public struct Diary: Equatable, Sendable {
    public private(set) var days: [Day: DayRecord] = [:]
    public var about = About()

    /// What does not belong to one day.
    public struct About: Codable, Equatable, Sendable {
        public var profile: Profile?
        public var plan: GoalPlan?
        public var settings = Settings()
        public var weights: [WeightEntry] = []
        /// The weight that the way to the goal is measured from. Set before older weights come in from Apple Health.
        public var startKg: Double?
        public var saved: [SavedFood] = []
        /// From versions that kept progress photos. Not shown any more, but still here, so that nobody's pictures are deleted unasked.
        public var bodyPhotos: [BodyPhoto] = []
        /// Workouts and weights the user deleted, so that Apple Health does not bring them back.
        public var deletedIds: Set<UUID> = []
        /// Ids of milestones reached. They stay, whatever happens to the log later.
        public var milestones: Set<String> = []

        public init() {}
    }

    public init() {}

    init(days: [Day: DayRecord], about: About) {
        self.days = days
        self.about = about
    }

    public subscript(day: Day) -> DayRecord {
        get { days[day] ?? DayRecord() }
        set { days[day] = newValue.isEmpty ? nil : newValue }
    }

    // MARK: Logging

    /// Adds a meal, or replaces the one with the same id, on whichever day that was.
    public mutating func log(_ meal: LoggedMeal) {
        // Taking out the only meal of a day drops the day, and its plan with it.
        let plan = days[meal.day]?.plan
        remove(mealId: meal.id)
        change(meal.day) { record in
            record.plan = plan
            record.meals.append(meal)
            record.meals.sort(by: Self.isEarlier)
        }
    }

    public mutating func log(_ exercise: Exercise, on day: Day) {
        change(day) { record in
            record.exercises.removeAll { $0.id == exercise.id }
            record.exercises.append(exercise)
            record.exercises.sort(by: Self.isEarlier)
        }
    }

    /// The last weigh-in of a day stands for that day.
    public mutating func log(_ weight: WeightEntry) {
        about.weights.removeAll { $0.day == weight.day }
        about.weights.append(weight)
        about.weights.sort { $0.day < $1.day }
    }

    /// Fills the days without a weigh-in from Apple Health, however old. Where a day has several, its last one counts.
    /// What the user logged here stays, and what they deleted does not come back.
    public mutating func takeIn(healthWeights: [WeightEntry]) {
        let start = startKg
        let ids = Set(healthWeights.map(\.id)), here = Dictionary(about.weights.map { ($0.day, $0.id) }) { $1 }
        var isNew = false
        for (day, entries) in Dictionary(grouping: healthWeights, by: \.day) {
            guard !entries.contains(where: { about.deletedIds.contains($0.id) }), let last = entries.max(by: Self.isEarlier) else { continue }
            if let id = here[day], id == last.id || !ids.contains(id) { continue }
            about.weights.removeAll { $0.day == day }
            about.weights.append(last)
            isNew = true
        }
        guard isNew else { return }
        about.weights.sort { $0.day < $1.day }
        if about.startKg == nil { about.startKg = start }
    }

    public mutating func setSteps(_ steps: Int?, on day: Day) { self[day].steps = steps }

    public mutating func remove(mealId id: UUID) {
        for (day, record) in days where record.meals.contains(where: { $0.id == id }) { self[day].meals.removeAll { $0.id == id } }
    }

    public mutating func remove(exerciseId id: UUID) {
        for (day, record) in days where record.exercises.contains(where: { $0.id == id }) { self[day].exercises.removeAll { $0.id == id } }
    }

    mutating func setFacts(steps: Int?, plan: GoalPlan?, on day: Day) {
        change(day) { ($0.steps, $0.plan) = (steps, plan) }
    }

    public func meal(_ id: UUID) -> LoggedMeal? { days.values.lazy.flatMap(\.meals).first { $0.id == id } }

    /// Applies from today on. Earlier days keep the plan they had.
    public mutating func setPlan(_ plan: GoalPlan, profile: Profile?, today: Day) {
        for (day, record) in days where day < today && record.plan == nil { days[day]?.plan = about.plan ?? plan }
        for day in days.keys where day >= today { days[day]?.plan = nil }
        about.plan = plan
        if let profile { about.profile = profile }
    }

    /// The same order on every phone, also for two entries of the same moment.
    private static func isEarlier(_ left: some Dated, _ right: some Dated) -> Bool { (left.date, left.id.uuidString) < (right.date, right.id.uuidString) }

    private mutating func change(_ day: Day, _ edit: (inout DayRecord) -> Void) {
        var record = self[day]
        edit(&record)
        self[day] = record
    }

    // MARK: Reading

    public func plan(on day: Day) -> GoalPlan? { days[day]?.plan ?? about.plan }

    /// Nil before the user has a plan.
    public func budget(on day: Day, calendar: Calendar) -> DayBudget? {
        guard let plan = plan(on: day) else { return nil }
        return DayBudget(
            plan: plan, today: dayLog(day, calendar: calendar), yesterday: days[day.adding(-1)].map { _ in dayLog(day.adding(-1), calendar: calendar) },
            addsBurned: about.settings.addsBurned, rollsOver: about.settings.rollsOver)
    }

    private func dayLog(_ day: Day, calendar: Calendar) -> DayLog {
        let weekday = calendar.component(.weekday, from: day.noon(in: calendar))
        let sinceWeekStart = (weekday - calendar.firstWeekday + 7) % 7
        let earlier = (0..<sinceWeekStart).reduce(0.0) { $0 + self[day.adding(-$1 - 1)].burnedKcal }
        return DayLog(foods: self[day].meals.map(\.meal.total), burnedKcal: self[day].burnedKcal, burnedEarlierKcal: earlier)
    }

    public var loggedDays: Set<Day> { Set(days.filter { $0.value.hasFood }.keys) }

    /// Days that ended close to the calorie goal. Today counts once it is close.
    public func daysOnGoal(calendar: Calendar) -> Set<Day> {
        loggedDays.filter { day in budget(on: day, calendar: calendar).map(Milestones.isOnTarget) ?? false }
    }

    public func loggingStreak(now: Date, calendar: Calendar) -> StreakTracker { StreakTracker(loggedDays: loggedDays, now: now, calendar: calendar) }
    public func goalStreak(now: Date, calendar: Calendar) -> StreakTracker { StreakTracker(loggedDays: daysOnGoal(calendar: calendar), now: now, calendar: calendar) }

    public var intake: IntakeHistory { IntakeHistory(days.map { (day: $0.key, nutrients: $0.value.total) }) }
    public var weightHistory: WeightHistory { WeightHistory(about.weights) }
    /// The weight at the start: the first weigh-in, or what the user gave on the first launch.
    public var startKg: Double? { about.startKg ?? about.weights.first?.kg ?? about.profile?.weightKg }
    /// The newest weigh-in, or the weight the user gave at the start.
    public var weightKg: Double? { about.weights.last?.kg ?? about.profile?.weightKg }

    /// Latest meals first, each title once.
    public func recentMeals(limit: Int = 30) -> [LoggedMeal] {
        var titles: Set<String> = []
        var recent: [LoggedMeal] = []
        for day in days.keys.sorted(by: >) {
            for meal in self[day].meals.reversed() where titles.insert(meal.meal.title.lowercased()).inserted {
                recent.append(meal)
                if recent.count == limit { return recent }
            }
        }
        return recent
    }

    public func milestoneFacts(now: Date, calendar: Calendar) -> MilestoneFacts {
        let today = Day(now, calendar: calendar)
        let meals = days.values.map(\.meals.count)
        return MilestoneFacts(
            longestStreak: loggingStreak(now: now, calendar: calendar).longest, mealsLogged: meals.reduce(0, +), mostMealsInADay: meals.max() ?? 0,
            daysOnTarget: daysOnGoal(calendar: calendar).filter { $0 < today }.count,
            barcodesScanned: days.values.reduce(0) { $0 + $1.meals.filter { $0.origin == .barcode }.count },
            startWeight: startKg, weight: weightKg,
            goalWeight: about.profile.flatMap { $0.goal == .maintain ? nil : $0.targetWeightKg })
    }

    /// Marks milestones reached since the last look, and returns them.
    public mutating func collectMilestones(now: Date, calendar: Calendar) -> [Milestone] {
        let fresh = Milestones.all(for: milestoneFacts(now: now, calendar: calendar)).filter { $0.isReached && !about.milestones.contains($0.id) }
        about.milestones.formUnion(fresh.map(\.id))
        return fresh
    }
}

extension MealAnalysis {
    /// One food with known figures: a product, a database row, or what the user typed.
    public init(name: String, grams: Double, per100: Nutrients, source: NutritionSource, kind: HealthScore.Kind = .food) {
        self.init(
            title: name, items: [MealItem(name: name, grams: grams, gramsLow: grams, gramsHigh: grams, per100: per100, source: source)],
            confidence: 1, kind: kind)
    }
}
