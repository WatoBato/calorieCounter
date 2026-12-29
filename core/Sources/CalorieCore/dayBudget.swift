import Foundation

/// What a person logged on one day.
public struct DayLog: Equatable, Sendable {
    public var foods: [Nutrients]
    /// Energy burned in workouts.
    public var burnedKcal: Double

    public init(foods: [Nutrients] = [], burnedKcal: Double = 0) {
        self.foods = foods
        self.burnedKcal = burnedKcal
    }

    var eaten: Nutrients { foods.reduce(.zero, +) }
    /// Water and other foods with no energy do not count as a logged day.
    var hasFood: Bool { eaten.kcal > 0 }
}

/// Where one day stands against the plan.
public struct DayBudget: Equatable, Sendable {
    public enum Balance: String, Sendable { case under, met, over }
    /// Color of a day in the week strip. The 100 and 200 kcal steps are our own choice.
    public enum Status: String, Sendable {
        /// At most 100 kcal over.
        case onTrack
        /// 100 to 200 kcal over.
        case close
        case over
        case noData
    }

    public struct Progress: Equatable, Sendable {
        public let eaten: Double
        public let goal: Double
        /// Below zero once past the goal.
        public var left: Double { goal - eaten }
        /// 1 at the goal, more past it.
        public var fraction: Double { goal > 0 ? eaten / goal : 0 }
    }

    public static let rolloverCap = 200.0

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
    public let status: Status
    /// Food was logged, but less than the plan's safe minimum. Only means something once the day is over.
    public let isBelowMinimum: Bool

    /// Whole calories left. Below zero when over.
    public var caloriesLeft: Int { Int(calories.left.rounded()) }
    public var balance: Balance { caloriesLeft > 0 ? .under : caloriesLeft < 0 ? .over : .met }

    /// Judges `yesterday` by the same `plan`. Pass `nil` when there is no yesterday.
    public init(plan: GoalPlan, today: DayLog, yesterday: DayLog?, addsBurned: Bool, rollsOver: Bool) {
        // The plan already counts the usual workouts, so only burn beyond that is extra.
        func credit(_ day: DayLog) -> Double {
            addsBurned ? max(0, day.burnedKcal - Double(plan.exerciseKcal)) : 0
        }
        let eaten = today.eaten
        burnedCredit = credit(today)
        if rollsOver, let yesterday, yesterday.hasFood {
            let unused = Double(plan.kcal) + credit(yesterday) - yesterday.eaten.kcal
            rolledOver = min(max(0, unused), Self.rolloverCap)
        } else {
            rolledOver = 0
        }
        calories = Progress(eaten: eaten.kcal, goal: Double(plan.kcal) + burnedCredit + rolledOver)
        protein = Progress(eaten: eaten.protein, goal: Double(plan.protein))
        carbs = Progress(eaten: eaten.carbs, goal: Double(plan.carbs))
        fat = Progress(eaten: eaten.fat, goal: Double(plan.fat))
        fiber = eaten.fiber.map { Progress(eaten: $0, goal: Double(plan.fiber)) }
        sugar = eaten.sugar.map { Progress(eaten: $0, goal: Double(plan.sugarLimit)) }
        sodium = eaten.sodium.map { Progress(eaten: $0, goal: Double(plan.sodiumLimit)) }

        let excess = -calories.left.rounded()
        status = !today.hasFood ? .noData : excess <= 100 ? .onTrack : excess <= 200 ? .close : .over
        isBelowMinimum = today.hasFood && eaten.kcal < Double(plan.minimumKcal)
    }
}
