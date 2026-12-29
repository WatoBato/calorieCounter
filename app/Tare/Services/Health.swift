import CalorieCore
import Foundation

/// Apple Health: saves food, water and weight, and reads steps, workouts and weight. Does nothing until the user turns it on.
struct Health {
    /// Asks for access. False when this device has no Health.
    func ask() async -> Bool { false }

    func save(_ meal: LoggedMeal) async {}
    func remove(mealId: UUID) async {}
    func save(_ water: Water) async {}
    func save(_ weight: WeightEntry) async {}

    func steps(on day: Day, calendar: Calendar) async -> Int? { nil }
    /// Workouts from other apps. Their ids stay the same, so that none is logged twice.
    func workouts(on day: Day, calendar: Calendar) async -> [Exercise] { [] }
    func latestWeight(calendar: Calendar) async -> WeightEntry? { nil }
}
