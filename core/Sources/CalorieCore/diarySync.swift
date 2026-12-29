import Foundation

/// The copy of the diary in the user's Transbay account: what this phone still has to send, and how far it has read.
///
/// The diary on the phone comes first and never waits for the network. The newest change of an entry wins.
public struct DiarySync: Codable, Equatable, Sendable {
    /// One entry of the diary, as the account names it.
    public struct Id: Codable, Hashable, Sendable {
        public var collection: String
        public var key: String
    }

    /// An entry on its way to or from the account. Without `json` it was deleted.
    public struct Change: Equatable, Sendable {
        public var id: Id
        public var json: Data?
        public var date: Date
    }

    /// The account that this belongs to.
    public let accountId: String?
    /// Changed on this phone and not sent yet, with the time of the change.
    public private(set) var waiting: [Id: Date] = [:]
    /// Where the next read of the account goes on.
    public private(set) var cursor = 0
    /// False until the first read of the account.
    private(set) var hasJoined = false
    /// The latest time in the account. A change on this phone gets a later one, also when a clock is wrong.
    private var latest = Date.distantPast

    /// The account takes no more than 64 KB for one entry.
    static let mostBytes = 60_000
    /// The account keeps times in whole milliseconds. Two that are this far apart stay apart there.
    static let tick = 0.002

    /// Stays in the account when its copy is deleted. Another phone then keeps its diary and stops saving,
    /// where the deletes alone would empty it. A phone that joins later passes over it.
    static let erased = Id(collection: "about", key: "erased")

    /// Joins a phone with an account, and loses nothing of either. Where both have an entry, the account's wins.
    public init(joining diary: Diary, accountId: String? = nil) {
        self.accountId = accountId
        rejoin(diary)
    }

    /// Joins the same account once more. The changes that wait still count as newer.
    public mutating func rejoin(_ diary: Diary) {
        (cursor, hasJoined) = (0, false)
        for id in diary.entryIds where waiting[id] == nil { waiting[id] = .distantPast }
    }

    /// Call with each change of the diary on this phone.
    public mutating func note(_ old: Diary, _ new: Diary, at now: Date) {
        // Later than the last change of the same entry too, which may be on its way.
        for id in Diary.changedIds(old, new) { waiting[id] = max(later(now), (waiting[id] ?? .distantPast).addingTimeInterval(2 * Self.tick)) }
    }

    private func later(_ now: Date) -> Date { max(now, latest.addingTimeInterval(2 * Self.tick)) }

    /// Puts what came from the account into the diary, and moves the cursor. False, with nothing changed, when another
    /// phone has deleted the copy: this one should stop saving.
    public mutating func apply(_ changes: [Change], cursor: Int, to diary: inout Diary, now: Date, today: Day) -> Bool {
        if hasJoined, changes.contains(where: { $0.id == Self.erased }) { return false }
        latest = changes.map(\.date).reduce(latest, max)
        let (old, now) = (diary, later(now))
        if !hasJoined {
            // A phone that joins keeps what it has, also when the account once deleted it.
            for change in changes where change.json == nil && waiting[change.id] != nil { waiting[change.id] = now }
        }
        let wanted = changes.filter { $0.id != Self.erased && waiting[$0.id, default: .distantPast] < $0.date.addingTimeInterval(Self.tick) }
        for change in wanted where change.id.collection != "days" { diary.apply(change) }
        diary.keepPlans(of: old, before: today)
        for change in wanted where change.id.collection == "days" { diary.apply(change) }
        // A day that lost its last entry has lost its plan too. The account has to hear of that.
        let isInAccount = Dictionary(wanted.map { ($0.id, $0.json != nil) }) { $1 }, isHere = diary.entryIds
        for id in isInAccount.keys { waiting[id] = nil }
        for id in Diary.changedIds(old, diary) where isInAccount[id] != isHere.contains(id) { waiting[id] = now }
        // What only this phone has is new to the account. A time ahead of now is from before the clock was set right.
        for (id, date) in waiting where date == .distantPast || date > now { waiting[id] = now }
        (self.cursor, hasJoined) = (cursor, true)
        return true
    }

    /// The next changes to send. Plans and steps go last: a day has to hold an entry before it can keep them.
    public func outgoing(_ diary: Diary, limit: Int = 100) -> [Change] {
        func place(_ id: Id) -> (Int, String, String) { (id.collection == "days" ? 1 : 0, id.collection, id.key) }
        let ids = waiting.keys.sorted { place($0) < place($1) }.prefix(limit)
        let entries = diary.entries(Set(ids))
        return ids.map { Change(id: $0, json: entries[$0], date: waiting[$0]!) }
    }

    /// Call when the account has taken the changes. An entry that changed again since stays in line.
    public mutating func sent(_ changes: [Change]) {
        latest = changes.map(\.date).reduce(latest, max)
        for change in changes where waiting[change.id] == change.date { waiting[change.id] = nil }
    }
}

extension Diary {
    /// What belongs to a day and is not an entry of its own.
    private struct DayFacts: Codable, Equatable {
        var steps: Int?
        var plan: GoalPlan?
    }

    private struct DayExercise: Codable {
        var day: Day
        var exercise: Exercise
    }

    /// Settings go along, except for those that hang on this phone's keys and permissions.
    private struct Facts: Codable, Equatable {
        var profile: Profile?
        var plan: GoalPlan?
        var settings: Settings
    }

    private var facts: Facts {
        var settings = about.settings
        settings.keepPhoneOnly(from: Settings())
        return Facts(profile: about.profile, plan: about.plan, settings: settings)
    }

    /// Every entry of some days with a way to encode it, and also those that belong to no day.
    private func forEachEntry(in days: some Sequence<Day>, andLasting: Bool, _ use: (DiarySync.Id, any Encodable) -> Void) {
        for day in days {
            guard let record = self.days[day] else { continue }
            for meal in record.meals { use(.init(collection: "meals", key: meal.id.uuidString), meal) }
            for exercise in record.exercises { use(.init(collection: "exercises", key: exercise.id.uuidString), DayExercise(day: day, exercise: exercise)) }
            for drink in record.water { use(.init(collection: "water", key: drink.id.uuidString), drink) }
            let facts = DayFacts(steps: record.steps, plan: record.plan)
            if facts != DayFacts() { use(.init(collection: "days", key: String(day.number)), facts) }
        }
        guard andLasting else { return }
        // By day, because the last weigh-in of a day stands for that day, whichever phone it was on.
        for weight in about.weights { use(.init(collection: "weights", key: String(weight.day.number)), weight) }
        for food in about.saved { use(.init(collection: "saved", key: food.id.uuidString), food) }
        // One by one, because no phone ever takes these back.
        for id in about.deletedIds { use(.init(collection: "deleted", key: id.uuidString), [String: String]()) }
        for id in about.milestones { use(.init(collection: "milestones", key: id), [String: String]()) }
        // A phone still at the first questions would empty the profile of the others.
        if about.settings.hasStarted { use(.init(collection: "about", key: "all"), facts) }
    }

    var entryIds: Set<DiarySync.Id> {
        var ids: Set<DiarySync.Id> = []
        forEachEntry(in: days.keys, andLasting: true) { id, _ in ids.insert(id) }
        return ids
    }

    /// The wanted entries as JSON. One that is gone from the diary is not in the answer.
    func entries(_ wanted: Set<DiarySync.Id>) -> [DiarySync.Id: Data] {
        var found: [DiarySync.Id: Data] = [:]
        forEachEntry(in: days.keys, andLasting: true) { id, entry in
            if wanted.contains(id) { found[id] = try? JSONEncoder().encode(entry) }
        }
        return found
    }

    /// Entries that were added, changed or deleted between two states of the diary.
    static func changedIds(_ old: Diary, _ new: Diary) -> Set<DiarySync.Id> {
        let days = Set(old.days.keys).union(new.days.keys).filter { old.days[$0] != new.days[$0] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func snapshot(_ diary: Diary) -> [DiarySync.Id: Data] {
            var entries: [DiarySync.Id: Data] = [:]
            diary.forEachEntry(in: days, andLasting: old.about != new.about) { id, entry in entries[id] = (try? encoder.encode(entry)) ?? Data() }
            return entries
        }
        let (before, after) = (snapshot(old), snapshot(new))
        return Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
    }

    /// Taking over entries can drop a day's plan, or give all days another one. Each day keeps the plan it had, and so does an earlier
    /// day without one of its own that only this phone knows.
    fileprivate mutating func keepPlans(of old: Diary, before today: Day) {
        let earlier = about.plan == old.about.plan ? nil : old.about.plan
        for (day, record) in old.days where days[day]?.plan == nil {
            if let plan = record.plan ?? (day < today && days[day] == record ? earlier : nil) { setFacts(steps: days[day]?.steps, plan: plan, on: day) }
        }
    }

    /// Takes over one entry from the account. One that this version can't read is left alone.
    fileprivate mutating func apply(_ change: DiarySync.Change) {
        let id = UUID(uuidString: change.id.key)
        func read<Entry: Decodable>(_ type: Entry.Type) -> Entry? { change.json.flatMap { try? JSONDecoder().decode(type, from: $0) } }
        switch change.id.collection {
        case "meals":
            if change.json == nil, let id { remove(mealId: id) } else if let meal = read(LoggedMeal.self) { log(meal) }
        case "exercises":
            guard change.json == nil || read(DayExercise.self) != nil, let id else { return }
            remove(exerciseId: id)
            if let entry = read(DayExercise.self) { log(entry.exercise, on: entry.day) }
        case "water":
            guard change.json == nil || read(Water.self) != nil, let id else { return }
            remove(waterId: id)
            if let drink = read(Water.self) { log(drink) }
        case "weights":
            if change.json == nil { about.weights.removeAll { String($0.day.number) == change.id.key } } else if let weight = read(WeightEntry.self) { log(weight) }
        case "saved":
            guard change.json != nil else { return about.saved.removeAll { $0.id == id } }
            guard let food = read(SavedFood.self) else { return }
            if let index = about.saved.firstIndex(where: { $0.id == id }) { about.saved[index] = food } else { about.saved.insert(food, at: 0) }
        case "days":
            guard let number = Int(change.id.key), let facts = change.json == nil ? DayFacts() : read(DayFacts.self) else { return }
            setFacts(steps: facts.steps, plan: facts.plan, on: Day(number: number))
        case "about":
            guard var facts = read(Facts.self) else { return }
            facts.settings.keepPhoneOnly(from: about.settings)
            (about.profile, about.plan, about.settings) = (facts.profile, facts.plan, facts.settings)
        case "deleted":
            if change.json != nil, let id { about.deletedIds.insert(id) }
        case "milestones":
            if change.json != nil { about.milestones.insert(change.id.key) }
        default: break
        }
    }
}

extension Settings {
    /// These hang on the keys and permissions of one phone.
    fileprivate mutating func keepPhoneOnly(from phone: Settings) {
        provider = phone.provider
        usesHealth = phone.usesHealth
        showsLiveActivity = phone.showsLiveActivity
        remindsMe = phone.remindsMe
        savesToAccount = phone.savesToAccount
    }
}
