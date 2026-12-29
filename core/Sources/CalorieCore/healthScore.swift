/// How good a meal (0 to 10) or a day (0 to 100) is for you, and why.
///
/// A meal uses the Nutri-Score 2023 points, which rate 100 g of food. Source: Santé publique France,
/// "Nutri-Score Questions & Answers", 26 June 2024, tables 5 to 10.
/// https://www.blv.admin.ch/dam/fr/sd-web/xemdwgNevqQT/faq-nutri-score-en.pdf
/// Our changes: whole grains count as plants, and the rules for red meat, cheese and sweeteners are left out.
///
/// A day uses the limits of the US Healthy Eating Index 2020, which rate a diet per 1,000 kcal.
/// https://epi.grants.cancer.gov/hei/hei-2020-table1.html
/// It is not a full index: see `day` for what stands in for the food groups we don't track.
public struct HealthScore: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case food, drink, nutsOrOil }

    public enum Reason: String, CaseIterable, Codable, Sendable {
        case highSugar, highSaturatedFat, highSodium, highEnergy, lowFiber, lowProtein, fewPlants
        case goodFiber, goodProtein, manyPlants

        public var text: String {
            switch self {
            case .highSugar: "High in sugar"
            case .highSaturatedFat: "High in saturated fat"
            case .highSodium: "High in sodium"
            case .highEnergy: "Many calories for its weight"
            case .lowFiber: "Low in fiber"
            case .lowProtein: "Low in protein"
            case .fewPlants: "Few fruits, vegetables or whole grains"
            case .goodFiber: "Good source of fiber"
            case .goodProtein: "Good source of protein"
            case .manyPlants: "Plenty of fruits, vegetables or whole grains"
            }
        }

        public var isGood: Bool { [.goodFiber, .goodProtein, .manyPlants].contains(self) }
    }

    public let value: Int
    public let outOf: Int
    /// What pulls the score down comes first, then what lifts it.
    public let reasons: [Reason]

    /// Items eaten together. For food, drinks add what is in them but not their weight, or a glass of water would lift the score.
    /// Milk drinks look like soup or yogurt here, so their weight does count.
    public static func meal(_ items: [MealItem], plantShare: Double? = nil, kind: Kind = .food) -> HealthScore? {
        let food = kind == .drink ? items : items.filter { !isThin($0.per100) }
        let grams = (food.isEmpty ? items : food).reduce(0) { $0 + $1.grams }
        return mealScore(items.map(\.nutrients), grams: grams, plantShare: plantShare, kind: kind)
    }

    /// Water with at most some sugar or alcohol in it: soda, juice, tea, beer.
    private static func isThin(_ per100: Nutrients) -> Bool {
        per100.protein + per100.fat <= 1.2 && per100.carbs < 20 && (per100.fiber ?? per100.carbs) < 0.4 && (per100.sodium ?? 0) <= 100
    }

    /// - Parameters:
    ///   - nutrients: Totals for one food or drink, not per 100 g. For several, pass the items: one gap in a sum costs the score.
    ///   - plantShare: Share of the weight that is fruit, vegetables, legumes or whole grains, 0 to 1. Leave out
    ///     potatoes. Count juice only when `kind` is `.drink`, and olive or avocado oil only when it is `.nutsOrOil`.
    /// - Returns: `nil` for water, black coffee and the like, for alcohol, and when sugar, saturated fat or sodium is unknown.
    public static func meal(_ nutrients: Nutrients, grams: Double, plantShare: Double? = nil, kind: Kind = .food) -> HealthScore? {
        mealScore([nutrients], grams: grams, plantShare: plantShare, kind: kind)
    }

    private static func mealScore(_ foods: [Nutrients], grams: Double, plantShare: Double?, kind: Kind) -> HealthScore? {
        guard grams > 0 else { return nil }
        let foods = foods.map { $0.scaled(by: 100 / grams) }
        let per100 = foods.reduce(.zero, +)
        // EU law calls a drink "energy-free" at up to 4 kcal in 100 ml (Regulation 1924/2006). Celery has 14.
        guard per100.kcal > 4 else { return nil }
        if kind == .drink, isAlcoholic(per100) { return nil }
        // Sugar can't exceed carbs, nor saturated fat total fat, so small totals earn 0 points either way.
        guard let sodium = total(.sodium, \.sodium, of: foods, slack: 0, in: \.kcal),
              let sugar = total(.sugar, \.sugar, of: foods, slack: 0.5, in: \.carbs),
              let saturatedFat = total(.saturatedFat, \.saturatedFat, of: foods, slack: 1, in: \.fat)
        else { return nil }
        let share = plantShare ?? 0
        let isDrink = kind == .drink

        let sugarPoints = points(sugar, isDrink
            ? [0.5, 2, 3.5, 5, 6, 7, 8, 9, 10, 11] : [3.4, 6.8, 10, 14, 17, 20, 24, 27, 31, 34, 37, 41, 44, 48, 51])
        let saltPoints = points(sodium * 2.5 / 1000, (1...20).map { Double($0) / 5 })
        let energyPoints: Int
        let fatPoints: Int
        if kind == .nutsOrOil {
            energyPoints = points(saturatedFat * 37, (1...10).map { Double($0) * 120 })
            let ratio = per100.fat > 0 ? saturatedFat / per100.fat * 100 : 0
            fatPoints = (0..<10).filter { ratio >= Double(10 + 6 * $0) }.count
        } else {
            energyPoints = points(per100.kcal * 4.184, isDrink
                ? [30, 90, 150, 210, 240, 270, 300, 330, 360, 390] : (1...10).map { Double($0) * 335 })
            fatPoints = points(saturatedFat, (1...10).map(Double.init))
        }
        let badPoints = energyPoints + sugarPoints + fatPoints + saltPoints

        var goodPoints = points(per100.fiber ?? 0, [3, 4.1, 5.2, 6.3, 7.4])
        goodPoints += points(share, isDrink ? [0.4, 0.4, 0.6, 0.6, 0.8, 0.8] : [0.4, 0.6, 0.8, 0.8, 0.8])
        if isDrink || badPoints < (kind == .nutsOrOil ? 7 : 11) {
            goodPoints += points(per100.protein, isDrink ? [1.2, 1.5, 1.8, 2.1, 2.4, 2.7, 3] : [2.4, 4.8, 7.2, 9.6, 12, 14, 17])
        }

        // Our own scale: for food, class A gives 8 to 10, B 7 to 8, C 4 to 7, D 1 to 4 and E 0.
        let (best, worst) = isDrink ? (-2.0, 11.0) : (-5.0, 20.0)
        let value = 10 * (worst - Double(badPoints - goodPoints)) / (worst - best)

        var reasons: Set<Reason> = []
        if sugarPoints >= 4, isDrink || share <= 0.8 { reasons.insert(.highSugar) }
        if fatPoints >= 4 { reasons.insert(.highSaturatedFat) }
        if saltPoints >= 4 { reasons.insert(.highSodium) }
        if energyPoints >= 4, kind == .food { reasons.insert(.highEnergy) }
        if let fiber = per100.fiber, !isDrink {
            let fiberMarks = fiber / per100.kcal * 1000 / fiberGoal
            if fiberMarks < 0.5 { reasons.insert(.lowFiber) } else if fiberMarks >= 1 { reasons.insert(.goodFiber) }
        }
        // A fifth of energy from protein is the EU limit for "high protein" (Regulation 1924/2006).
        if per100.protein * 4 >= 0.2 * per100.kcal { reasons.insert(.goodProtein) }
        if let plantShare, kind == .food {
            if plantShare <= 0.4 { reasons.insert(.fewPlants) } else if plantShare > 0.8 { reasons.insert(.manyPlants) }
        }
        return HealthScore(value: Int(min(10, max(0, value)).rounded()), outOf: 10, reasons: Reason.allCases.filter(reasons.contains))
    }

    /// Weights follow the index: 10 each for sodium, saturated fat, added sugar and protein foods, 30 for fruit,
    /// vegetables and whole grains. We add 10 for fiber. Dairy, refined grains and unsaturated fats are left out.
    ///
    /// - Parameters:
    ///   - foods: One entry for each food and drink. A sum hides the sugar in drinks, and one gap in it costs the score.
    ///   - minimumKcal: The plan's `minimumKcal`.
    ///   - plantShare: As in `meal`, for all food eaten, without drinks. When unknown, plants are left out of the score.
    /// - Returns: `nil` under the minimum, so that eating very little never earns a score, and when a nutrient we need is unknown.
    ///   Alcoholic drinks count for their sugar only.
    public static func day(_ foods: [Nutrients], minimumKcal: Int, plantShare: Double? = nil) -> HealthScore? {
        let sober = foods.filter { !isAlcoholic($0) }
        let nutrients = sober.reduce(.zero, +)
        guard nutrients.kcal >= Double(minimumKcal) else { return nil }
        // Our own choice: foods with 2% of the day's energy may leave a value out. That moves the score by a few points at most.
        let slack = 0.02 * nutrients.kcal
        guard let sodium = total(.sodium, \.sodium, of: sober, slack: slack, in: \.kcal),
              let saturatedFat = total(.saturatedFat, \.saturatedFat, of: sober, slack: slack / 9, in: \.fat),
              let fiber = total(.fiber, \.fiber, of: sober, slack: slack / 4, in: \.carbs),
              let sugar = total(.sugar, \.sugar, of: foods, slack: slack / 4, in: \.carbs)
        else { return nil }
        let thousands = nutrients.kcal / 1000
        // The index limits added sugar. We only know total sugar, so take off the plants' share as a rough guess, but not from
        // soda, juice or sweets: whole fruit has at most about 17 g of sugar to a gram of fiber (grapes).
        let bareSugar = foods.reduce(0) { sum, food in
            let sugar = food.sugar ?? 0
            return sugar > 20 * (food.fiber ?? 0) ? sum + sugar : sum
        }
        let addedSugar = bareSugar + (sugar - bareSugar) * (1 - (plantShare ?? 0))

        var parts: [(marks: Double, weight: Double, bad: Reason, good: Reason?)] = [
            (marks(addedSugar * 4 / nutrients.kcal, zeroAt: 0.26, fullAt: 0.065), 10, .highSugar, nil),
            (marks(saturatedFat * 9 / nutrients.kcal, zeroAt: 0.16, fullAt: 0.08), 10, .highSaturatedFat, nil),
            (marks(sodium / 1000 / thousands, zeroAt: 2, fullAt: 1.1), 10, .highSodium, nil),
            (marks(fiber / thousands, zeroAt: 0, fullAt: fiberGoal), 10, .lowFiber, .goodFiber),
            // The US Daily Value: 50 g in 2,000 kcal.
            (marks(nutrients.protein / thousands, zeroAt: 0, fullAt: 25), 10, .lowProtein, .goodProtein),
        ]
        if let plantShare {
            // MyPlate: fill half the plate with fruit and vegetables.
            parts.append((marks(plantShare, zeroAt: 0, fullAt: 0.5), 30, .fewPlants, .manyPlants))
        }
        let earned = parts.reduce(0) { $0 + $1.marks * $1.weight }
        let possible = parts.reduce(0) { $0 + $1.weight }
        let reasons = Set(parts.compactMap { $0.marks < 0.5 ? $0.bad : $0.marks >= 1 ? $0.good : nil })
        return HealthScore(value: Int((100 * earned / possible).rounded()), outOf: 100, reasons: Reason.allCases.filter(reasons.contains))
    }

    /// Grams per 1,000 kcal, from the Dietary Guidelines for Americans.
    private static let fiberGoal = 14.0

    /// Alcohol's energy is missing from the macros, and neither score covers it.
    private static func isAlcoholic(_ nutrients: Nutrients) -> Bool { nutrients.macroEnergy < 0.75 * nutrients.kcal }

    /// Adds up a nutrient. `nil` if the foods that don't fully list it hold more than `slack` of `whole`, which bounds what is missing.
    private static func total(
        _ detail: Nutrients.Detail, _ part: (Nutrients) -> Double?, of foods: [Nutrients], slack: Double, in whole: (Nutrients) -> Double
    ) -> Double? {
        let unlisted = foods.filter { part($0) == nil || $0.partial.contains(detail) }.reduce(0) { $0 + whole($1) }
        return unlisted > slack ? nil : foods.reduce(0) { $0 + (part($1) ?? 0) }
    }

    /// One point for each limit passed. The margin hides rounding from the per-100 g sums.
    private static func points(_ value: Double, _ limits: [Double]) -> Int {
        limits.filter { value > $0 + 1e-9 }.count
    }

    private static func marks(_ value: Double, zeroAt: Double, fullAt: Double) -> Double {
        min(1, max(0, (value - zeroAt) / (fullAt - zeroAt)))
    }
}
