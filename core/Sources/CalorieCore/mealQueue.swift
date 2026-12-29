import Foundation

/// A meal the user has logged and the AI has not counted yet.
public struct QueuedMeal: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let request: MealRequest
    /// When the user logged it. The meal belongs to this day, however late it is counted.
    public let loggedAt: Date
    /// Set when the user corrects a meal that was already counted. It keeps its id.
    public var modifies: Modification?
    /// The meal's id on the relay, once a routine is working on it.
    public internal(set) var relayId: String?
    public internal(set) var startedAt: Date?
    /// Tries that failed for a reason that may pass, such as no network.
    public internal(set) var failedTries = 0
    /// Set when waiting won't help and the user has to act. Text for the user.
    public internal(set) var problem: String?
}

/// A correction in the user's words: "it was turkey", "half the rice".
public struct Modification: Codable, Equatable, Sendable {
    public var meal: MealAnalysis
    public var words: String

    public init(meal: MealAnalysis, words: String) {
        self.meal = meal
        self.words = words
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
    /// When the limit ends, if the provider said so.
    public var limitResets: Date? { isAtLimit && blindWaits == 0 ? pausedUntil : nil }
    /// How many limits in a row came without a reset time.
    private var blindWaits = 0

    static let blindWaitMinutes = [5.0, 15, 30, 60]
    static let mostTries = 5

    public init() {}

    @discardableResult
    public mutating func add(_ request: MealRequest, at date: Date, id: UUID = UUID(), modifies: Modification? = nil) -> QueuedMeal {
        meals.removeAll { $0.id == id }
        let meal = QueuedMeal(id: id, request: request, loggedAt: date, modifies: modifies)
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
        // A lost connection while a routine works is no failure of the meal: its answer waits on the relay.
        if meals[index].relayId != nil {
            switch error as? ModelError {
            case .network, .overloaded, .rateLimited: return
            default: (meals[index].relayId, meals[index].startedAt) = (nil, nil)
            }
        }
        switch error as? ModelError {
        case .rateLimited(let retryAfter):
            guard waitsForReset else {
                meals[index].problem = "You have reached your AI limit."
                return
            }
            if let retryAfter, retryAfter.isFinite, retryAfter > 0 {
                pausedUntil = now.addingTimeInterval(retryAfter)
                blindWaits = 0
            } else {
                pausedUntil = now.addingTimeInterval(60 * Self.blindWaitMinutes[min(blindWaits, Self.blindWaitMinutes.count - 1)])
                blindWaits += 1
            }
            isAtLimit = true
        case .overloaded, .network, .badAnswer:
            meals[index].failedTries += 1
            isAtLimit = false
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

    /// Tries everything again: the user tapped "Try now", raised a limit or changed the provider.
    public mutating func retryAll() {
        endPause()
        for index in meals.indices {
            guard meals[index].problem != nil else { continue }
            meals[index].problem = nil
            meals[index].failedTries = 0
        }
    }

    private mutating func endPause() {
        pausedUntil = nil
        isAtLimit = false
        blindWaits = 0
    }
}
