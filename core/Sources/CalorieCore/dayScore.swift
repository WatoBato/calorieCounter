extension DayRecord {
    /// The day's health score, 0 to 100. Nil until the plan's `minimumKcal` is eaten, or when a food leaves out what the score needs.
    public func healthScore(minimumKcal: Int) -> HealthScore? {
        let foods = meals.flatMap { logged in
            logged.meal.items.map { $0.nutrients.scaled(by: logged.meal.servings * logged.meal.shareEaten) }
        }
        return HealthScore.day(foods, minimumKcal: minimumKcal, plantShare: plantShare)
    }

    /// Share of the day's food, by weight, that is plants. Nil when a meal does not say. Drinks don't count.
    private var plantShare: Double? {
        let foods = meals.map(\.meal).filter { $0.kind != .drink }
        let grams = foods.reduce(0) { $0 + $1.totalGrams }
        guard grams > 0, foods.allSatisfy({ $0.plantShare != nil }) else { return nil }
        return foods.reduce(0) { $0 + ($1.plantShare ?? 0) * $1.totalGrams } / grams
    }
}
