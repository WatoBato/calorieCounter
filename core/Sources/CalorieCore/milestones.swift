public struct Milestone: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    /// 0...1
    public let progress: Double
    public var isReached: Bool { progress >= 1 }
}

/// Counts over the user's whole log. Save the ids of reached milestones: deleting food or a new weight goal can lower progress.
public struct MilestoneFacts: Equatable, Sendable {
    public var longestStreak: Int
    public var mealsLogged: Int
    public var mostMealsInADay: Int
    public var daysWaterGoalMet: Int
    /// Finished days that pass `Milestones.isOnTarget`. They need not be in a row.
    public var daysOnTarget: Int
    public var barcodesScanned: Int
    public var startWeight: Double?
    public var weight: Double?
    public var goalWeight: Double?

    public init(
        longestStreak: Int = 0, mealsLogged: Int = 0, mostMealsInADay: Int = 0, daysWaterGoalMet: Int = 0, daysOnTarget: Int = 0,
        barcodesScanned: Int = 0, startWeight: Double? = nil, weight: Double? = nil, goalWeight: Double? = nil
    ) {
        self.longestStreak = longestStreak
        self.mealsLogged = mealsLogged
        self.mostMealsInADay = mostMealsInADay
        self.daysWaterGoalMet = daysWaterGoalMet
        self.daysOnTarget = daysOnTarget
        self.barcodesScanned = barcodesScanned
        self.startWeight = startWeight
        self.weight = weight
        self.goalWeight = goalWeight
    }

    /// Works for goals to lose and to gain.
    var weightProgress: Double {
        guard let startWeight, let weight, let goalWeight, startWeight != goalWeight else { return 0 }
        return min(1, max(0, (weight - startWeight) / (goalWeight - startWeight)))
    }
}

public enum Milestones {
    /// Within 10% of the goal either way, and not below the plan's safe minimum.
    public static func isOnTarget(_ budget: DayBudget) -> Bool {
        let (kcal, goal) = (budget.calories.eaten, budget.calories.goal)
        return goal > 0 && abs(kcal - goal) * 10 <= goal && !budget.isBelowMinimum
    }

    public static func all(for facts: MilestoneFacts) -> [Milestone] {
        func counted(_ id: String, _ title: String, _ detail: String, _ count: Int, of target: Int) -> Milestone {
            Milestone(id: id, title: title, detail: detail, progress: min(1, max(0, Double(count) / Double(target))))
        }
        let streaks = [
            (3, "Kettle On"), (7, "Seven Suppers"), (14, "Slow Simmer"), (30, "Month of Plates"), (50, "Well Seasoned"),
            (100, "Cast Iron"), (365, "Four Harvests"),
        ].map { counted("streak\($0)", $1, "Log food \($0) days in a row.", facts.longestStreak, of: $0) }
        let meals = [(1, "Opening Crumb"), (5, "Handful"), (50, "Stocked Pantry"), (500, "Grand Banquet")]
            .map { counted("meals\($0)", $1, $0 == 1 ? "Log your first meal." : "Log \($0) meals.", facts.mealsLogged, of: $0) }
        let onTarget = [(7, "Level Spoon"), (30, "Good Measure")]
            .map { counted("onTarget\($0)", $1, "Finish \($0) days within 10% of your calorie goal and not under your safe minimum.", facts.daysOnTarget, of: $0) }
        return streaks + meals + [
            counted("threeMeals", "Three Squares", "Log three meals in one day.", facts.mostMealsInADay, of: 3),
            counted("waterGoal", "Full Jug", "Meet your water goal for a day.", facts.daysWaterGoalMet, of: 1),
        ] + onTarget + [
            counted("firstBarcode", "Shelf Reader", "Scan your first barcode.", facts.barcodesScanned, of: 1),
            Milestone(id: "weightGoal", title: "Scale Settled", detail: "Reach your goal weight.", progress: facts.weightProgress),
        ]
    }
}
