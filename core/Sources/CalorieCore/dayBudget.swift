import Foundation

/// What a person logged on one day.
public struct DayLog: Equatable, Sendable {
    public var foods: [Nutrients]
    /// Energy burned in workouts.
    public var burnedKcal: Double
    /// Energy burned in workouts on earlier days of the same week.
    public var burnedEarlierKcal: Double

    public init(foods: [Nutrients] = [], burnedKcal: Double = 0, burnedEarlierKcal: Double = 0) {
        self.foods = foods
        self.burnedKcal = burnedKcal
        self.burnedEarlierKcal = burnedEarlierKcal
    }

    var eaten: Nutrients { foods.reduce(.zero, +) }
    /// Water and other foods with no energy do not count as a logged day.
    var hasFood: Bool { eaten.kcal > 0 }
}

/// Where one day stands against the plan.
public struct DayBudget: Equatable, Sendable {
    public enum Balance: String, Sendable { case under, met, over }
    public struct Progress: Equatable, Sendable {
        public let eaten: Double
        public let goal: Double
        /// True when a food eaten did not say how much it holds, so `eaten` is a lower limit: show "at least".
        public var isPartial = false
        /// Below zero once past the goal.
        public var left: Double { goal - eaten }
        /// 1 at the goal, more past it.
        public var fraction: Double { goal > 0 ? eaten / goal : 0 }
    }

    public static let rolloverCap = 200.0
    // Our own choice: with less than half the plan logged, most likely some food is missing.
    static let loggedShare = 0.5

    /// Burned calories added to today.
    public let burnedCredit: Double
    /// Unused calories carried from yesterday.
    public let rolledOver: Double
    public let calories: Progress
    public let protein: Progress
    public let carbs: Progress
    public let fat: Progress
    /// `nil` when no food today lists it.
    public let fiber: Progress?
    public let sugar: Progress?
    public let sodium: Progress?

    /// Whole calories left. Below zero when over. Stops at a million, because `Int` crashes on a huge or infinite entry.
    public var caloriesLeft: Int { Int(min(1e6, max(-1e6, calories.left)).rounded()) }
    public var balance: Balance { caloriesLeft > 0 ? .under : caloriesLeft < 0 ? .over : .met }

    /// Judges `yesterday` by the same `plan`. Pass `nil` when there is no yesterday.
    public init(plan: GoalPlan, today: DayLog, yesterday: DayLog?, addsBurned: Bool, rollsOver: Bool) {
        // The plan spreads a week of usual workouts over seven days, so burn is extra only once the week passes that sum.
        func extraBurn(_ day: DayLog) -> Double {
            min(day.burnedKcal, max(0, day.burnedEarlierKcal + day.burnedKcal - 7 * Double(plan.exerciseKcal)))
        }
        let eaten = today.eaten
        burnedCredit = addsBurned ? extraBurn(today) : 0
        if rollsOver, let yesterday, yesterday.eaten.kcal >= Self.loggedShare * Double(plan.kcal) {
            let unused = Double(plan.kcal) + (addsBurned ? extraBurn(yesterday) : 0) - yesterday.eaten.kcal
            rolledOver = min(max(0, unused), Self.rolloverCap)
        } else {
            rolledOver = 0
        }
        calories = Progress(eaten: eaten.kcal, goal: Double(plan.kcal) + burnedCredit + rolledOver)
        protein = Progress(eaten: eaten.protein, goal: Double(plan.protein))
        carbs = Progress(eaten: eaten.carbs, goal: Double(plan.carbs))
        fat = Progress(eaten: eaten.fat, goal: Double(plan.fat))
        fiber = eaten.fiber.map { Progress(eaten: $0, goal: Double(plan.fiber), isPartial: eaten.partial.contains(.fiber)) }
        sugar = eaten.sugar.map { Progress(eaten: $0, goal: Double(plan.sugarLimit), isPartial: eaten.partial.contains(.sugar)) }
        sodium = eaten.sodium.map { Progress(eaten: $0, goal: Double(plan.sodiumLimit), isPartial: eaten.partial.contains(.sodium)) }
    }
}
