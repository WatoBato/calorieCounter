import Foundation

/// A meal the user has logged and the AI has not counted yet.
public struct QueuedMeal: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let request: MealRequest
    /// When the user logged it. The meal belongs to this day, however late it is counted.
    public let loggedAt: Date
    /// The meal's id on the relay, once a routine is working on it.
    public internal(set) var relayId: String?
    /// Tries that failed for a reason that may pass, such as no network.
    public internal(set) var failedTries = 0
    /// Set when waiting won't help and the user has to act. Text for the user.
    public internal(set) var problem: String?
}

/// Meals waiting to be counted. Holds them through usage limits, and says when to try again.
/// The app saves it to disk after each change.
public struct MealQueue: Codable, Equatable, Sendable {
    public private(set) var meals: [QueuedMeal] = []
    /// No meal is tried before this time.
    public private(set) var pausedUntil: Date?
    /// True when a usage limit caused the pause, so the app can say so.
    public private(set) var isAtLimit = false
    /// How many limits in a row came without a reset time.
    private var blindWaits = 0

    static let blindWaitMinutes = [5.0, 15, 30, 60]
    static let mostTries = 5

    public init() {}

    @discardableResult
    public mutating func add(_ request: MealRequest, at date: Date, id: UUID = UUID()) -> QueuedMeal {
        let meal = QueuedMeal(id: id, request: request, loggedAt: date)
        meals.append(meal)
        return meal
    }

    /// The meal to count now: the oldest that waits for nothing. Nil during a pause.
    public func next(at now: Date) -> QueuedMeal? {
        if let pausedUntil, now < pausedUntil { return nil }
        return meals.first { $0.problem == nil }
    }

    /// Call when a routine has started on a meal, or with nil when it has to start again.
    public mutating func setRelayId(_ relayId: String?, for id: UUID) {
        guard let index = meals.firstIndex(where: { $0.id == id }) else { return }
        meals[index].relayId = relayId
    }

    /// Call when a meal was counted, or when the user deletes it.
    public mutating func remove(_ id: UUID, wasCounted: Bool) {
        meals.removeAll { $0.id == id }
        if wasCounted { endPause() }
    }

    /// Call when counting a meal failed. With `waitsForReset` off, a limit is a problem for the user to solve.
    public mutating func fail(_ id: UUID, with error: any Error, at now: Date, waitsForReset: Bool = true) {
        guard let index = meals.firstIndex(where: { $0.id == id }) else { return }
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
