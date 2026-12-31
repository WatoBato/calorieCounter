import Foundation

/// A meal the user has logged and the AI has not counted yet.
public struct QueuedMeal: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let request: MealRequest
    public let loggedAt: Date
    /// The day where the user was. The meal belongs to it, however late it is counted and wherever the user is then.
    public let day: Day
    /// Set when the user corrects a meal that was already counted. It keeps its id.
    public var modifies: Modification?
    /// The meal's id on the relay, once a routine is working on it.
    public internal(set) var relayId: String?
    public internal(set) var startedAt: Date?
    /// Tries that failed for a reason that may pass, such as a busy server.
    public internal(set) var failedTries = 0
    /// Set when waiting won't help and the user has to act. Text for the user.
    public internal(set) var problem: String?
}

/// A correction in the user's words ("it was turkey", "half the rice"), by new details in the request, or both.
public struct Modification: Codable, Equatable, Sendable {
    /// `size` is the container too.
    public enum Detail: String, Codable, Sendable { case place, size, weight }

    public var meal: MealAnalysis
    public var words: String
    /// Nil in a queue from an earlier version.
    public private(set) var details: Set<Detail>?

    public init(meal: MealAnalysis, words: String, details: Set<Detail> = []) {
        self.meal = meal
        self.words = words
        self.details = details
    }

    public func changes(_ detail: Detail) -> Bool { details?.contains(detail) == true }

    /// For the AI, after the details as they are now.
    var text: String {
        var lines = [MealAnalyzer.describe(meal)]
        if let details, !details.isEmpty {
            let names = [(Detail.place, "place or brand"), (.size, "container or sizes"), (.weight, "weight")].filter { details.contains($0.0) }.map(\.1)
            lines.append("The user has since changed the \(names.joined(separator: ", ")). The details above are the new ones: work out the amounts again with them.")
        }
        if !words.isEmpty { lines.append("The user says: \(words)") }
        return lines.joined(separator: "\n")
    }
}

extension MealRequest {
    /// Which details differ from an earlier request.
    public func changedDetails(since old: MealRequest) -> Set<Modification.Detail> {
        var changed: Set<Modification.Detail> = []
        if place != old.place { changed.insert(.place) }
        if vessel != old.vessel || dimensions != old.dimensions { changed.insert(.size) }
        if knownGrams != old.knownGrams { changed.insert(.weight) }
        return changed
    }
}

/// Meals waiting to be counted. Holds them through usage limits, and says when to try again.
/// The app saves it to disk after each change.
public struct MealQueue: Codable, Equatable, Sendable {
    public private(set) var meals: [QueuedMeal] = []
    /// No meal is tried before this time.
    public private(set) var pausedUntil: Date?
    /// True when a usage limit caused the pause, so the app can say so.
    public private(set) var isAtLimit = false
    /// When the limit ends, if the provider said so and a meal waits for it.
    public var limitResets: Date? {
        isAtLimit && blindWaits == 0 && meals.contains { $0.problem == nil && $0.relayId == nil } ? pausedUntil : nil
    }
    /// How many pauses in a row came without an end: a limit that gave no reset time, or no network.
    private var blindWaits = 0

    static let limitWaitMinutes = [5.0, 15, 30, 60]
    static let offlineWaitMinutes = [0.5, 1, 2, 5, 15, 30, 60]
    static let mostTries = 5

    public init() {}

    @discardableResult
    public mutating func add(
        _ request: MealRequest, at date: Date, calendar: Calendar = .autoupdatingCurrent, id: UUID = UUID(), modifies: Modification? = nil
    ) -> QueuedMeal {
        meals.removeAll { $0.id == id }
        let meal = QueuedMeal(id: id, request: request, loggedAt: date, day: Day(date, calendar: calendar), modifies: modifies)
        meals.append(meal)
        return meal
    }

    /// The meal to count now: the oldest that waits for nothing. Nil during a pause.
    public func next(at now: Date) -> QueuedMeal? {
        if let pausedUntil, now < pausedUntil { return nil }
        return meals.first { $0.problem == nil && $0.relayId == nil }
    }

    /// Meals a routine has in hand. A limit on new ones does not stop their answers.
    public var inHand: [QueuedMeal] { meals.filter { $0.problem == nil && $0.relayId != nil } }

    /// Call when a routine has started on a meal.
    public mutating func start(_ id: UUID, relayId: String, at now: Date) {
        guard let index = meals.firstIndex(where: { $0.id == id }), meals[index].relayId == nil else { return }
        meals[index].relayId = relayId
        meals[index].startedAt = now
        endPause()
    }

    /// Call when a meal was counted, or when the user deletes it.
    public mutating func remove(_ id: UUID, wasCounted: Bool) {
        meals.removeAll { $0.id == id }
        if wasCounted { endPause() }
    }

    /// Call when counting a meal failed. With `waitsForReset` off, a limit is a problem for the user to solve.
    public mutating func fail(_ id: UUID, with error: any Error, at now: Date, waitsForReset: Bool = true) {
        guard let index = meals.firstIndex(where: { $0.id == id }) else { return }
        let error = error as? ModelError
        if meals[index].relayId != nil {
            switch error {
            // No failure of the meal: its answer waits on the relay.
            case .network, .overloaded, .rateLimited, .server(status: 500..., message: _): return
            // The answer is gone or no use, so the routine has to start again.
            case .badAnswer: (meals[index].relayId, meals[index].startedAt) = (nil, nil)
            default: break
            }
        }
        switch error {
        case .rateLimited(let retryAfter):
            guard waitsForReset else {
                meals[index].problem = "You have reached your AI limit."
                return
            }
            if let retryAfter, retryAfter.isFinite, retryAfter > 0 {
                // No provider asks for more than a month.
                pausedUntil = now.addingTimeInterval(min(retryAfter, 31 * 86_400))
                blindWaits = 0
                isAtLimit = true
            } else {
                waitBlindly(Self.limitWaitMinutes, atLimit: true, from: now)
            }
        // Never gives up: the meal is fine, and the network comes back.
        case .network: waitBlindly(Self.offlineWaitMinutes, atLimit: false, from: now)
        case .overloaded, .badAnswer, .server(status: 500..., message: _):
            meals[index].failedTries += 1
            (isAtLimit, blindWaits) = (false, 0)
            if meals[index].failedTries >= Self.mostTries {
                meals[index].problem = "This meal could not be counted. Try again, or type it in."
            } else {
                pausedUntil = now.addingTimeInterval(15 * pow(2, Double(meals[index].failedTries)))
            }
        case .missingKey, .badKey: meals[index].problem = "Check your AI provider in You."
        case .refused: meals[index].problem = "The AI would not answer for this photo. Type the meal in instead."
        // Holds the monthly spend cap too, whose message says when access comes back.
        case .server(_, let message): meals[index].problem = message
        case nil: meals[index].problem = "This meal could not be counted. Try again, or type it in."
        }
    }

    private mutating func waitBlindly(_ minutes: [Double], atLimit: Bool, from now: Date) {
        if isAtLimit != atLimit { (isAtLimit, blindWaits) = (atLimit, 0) }
        pausedUntil = now.addingTimeInterval(60 * minutes[min(blindWaits, minutes.count - 1)])
        blindWaits += 1
    }

    /// Tries everything again: the user tapped "Try now", raised a limit or changed the provider.
    public mutating func retryAll() {
        endPause()
        for index in meals.indices {
            guard meals[index].problem != nil else { continue }
            meals[index].problem = nil
            meals[index].failedTries = 0
        }
    }

    /// Ends a pause for want of a network: the app opened, or the network is back.
    public mutating func goOn() { if !isAtLimit, blindWaits > 0 { endPause() } }

    /// Takes the meals back from a routine: the user picked another AI.
    public mutating func takeBack() {
        for index in meals.indices { (meals[index].relayId, meals[index].startedAt) = (nil, nil) }
    }

    private mutating func endPause() {
        pausedUntil = nil
        isAtLimit = false
        blindWaits = 0
    }
}
