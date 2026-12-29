import Foundation

/// Counts queued meals with whichever AI the user picked.
public struct MealCounter: Sendable {
    public enum Way: Sendable {
        case direct(MealAnalyzer)
        case routine(RoutineClient)
    }

    public enum Outcome: Sendable {
        case counted(MealAnalysis)
        /// The routine has the meal. Ask again later.
        case working(relayId: String)
    }

    /// A routine that says nothing for this long is taken as failed.
    public static let longestRoutine = 30.0 * 60

    public var way: Way

    public init(_ way: Way) { self.way = way }

    /// Takes one meal as far as it goes now. Cancelling is safe: a routine goes on, and its answer waits on the relay.
    public func work(on meal: QueuedMeal, now: Date = Date()) async throws -> Outcome {
        switch way {
        case .direct(let analyzer):
            guard let change = meal.modifies else { return .counted(try await analyzer.analyze(meal.request)) }
            return .counted(try await analyzer.refine(change.meal, request: meal.request, correction: change.words))
        case .routine(let client):
            guard let id = meal.relayId else {
                let earlier = meal.modifies.map { "\(MealAnalyzer.describe($0.meal))\nThe user says: \($0.words)" }
                return .working(relayId: try await client.start(meal.request, correcting: earlier))
            }
            let isLate = meal.startedAt.map { now.timeIntervalSince($0) > Self.longestRoutine } ?? false
            do {
                if let counted = try await client.collect(id, request: meal.request, correcting: meal.modifies) { return .counted(counted) }
            } catch ModelError.rateLimited where isLate, ModelError.overloaded where isLate {}  // The relay is shut, perhaps for days.
            if isLate {
                await client.discard(id)
                throw ModelError.badAnswer("The routine did not answer.")
            }
            return .working(relayId: id)
        }
    }
}
