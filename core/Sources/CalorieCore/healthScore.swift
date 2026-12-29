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

    /// - Parameters:
    ///   - nutrients: Totals for the meal, not per 100 g.
    ///   - plantShare: Share of the weight that is fruit, vegetables, legumes or whole grains, 0 to 1. Leave out
    ///     potatoes. Count juice only when `kind` is `.drink`, and olive or avocado oil only when it is `.nutsOrOil`.
    /// - Returns: `nil` for water, black coffee and the like, for alcohol, and when sugar, saturated fat or sodium is unknown.
    public static func meal(_ nutrients: Nutrients, grams: Double, plantShare: Double? = nil, kind: Kind = .food) -> HealthScore? {
        // A large black coffee has about 6 kcal.
        guard grams > 0, nutrients.kcal >= 15 else { return nil }
        // Nutri-Score does not cover alcohol, whose energy is missing from the macros.
        if kind == .drink, nutrients.macroEnergy < 0.75 * nutrients.kcal { return nil }
        let per100 = nutrients.scaled(by: 100 / grams)
        // Sugar can't exceed carbs, nor saturated fat total fat, so small totals earn 0 points either way.
        guard let sodium = per100.sodium,
              let sugar = per100.sugar ?? (per100.carbs <= 0.5 ? 0 : nil),
              let saturatedFat = per100.saturatedFat ?? (per100.fat <= 1 ? 0 : nil)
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
        if let fiber = nutrients.fiber, !isDrink {
            let fiberMarks = fiber / nutrients.kcal * 1000 / fiberGoal
            if fiberMarks < 0.5 { reasons.insert(.lowFiber) } else if fiberMarks >= 1 { reasons.insert(.goodFiber) }
        }
        // A fifth of energy from protein is the EU limit for "high protein" (Regulation 1924/2006).
        if nutrients.protein * 4 >= 0.2 * nutrients.kcal { reasons.insert(.goodProtein) }
        if let plantShare, kind == .food {
            if plantShare <= 0.4 { reasons.insert(.fewPlants) } else if plantShare > 0.8 { reasons.insert(.manyPlants) }
        }
        return HealthScore(value: Int(min(10, max(0, value)).rounded()), outOf: 10, reasons: Reason.allCases.filter(reasons.contains))
    }

    /// Weights follow the index: 10 each for sodium, saturated fat, added sugar and protein foods, 30 for fruit,
    /// vegetables and whole grains. We add 10 for fiber. Dairy, refined grains and unsaturated fats are left out.
    ///
    /// - Parameter plantShare: As in `meal`, for all food eaten, without drinks. When unknown, plants are left out of the score.
    /// - Returns: `nil` under 800 kcal, so that eating very little never earns a score, and when a nutrient we need is unknown.
    public static func day(_ nutrients: Nutrients, plantShare: Double? = nil) -> HealthScore? {
        guard nutrients.kcal >= 800, let sodium = nutrients.sodium, let saturatedFat = nutrients.saturatedFat,
              let sugar = nutrients.sugar, let fiber = nutrients.fiber
        else { return nil }
        let thousands = nutrients.kcal / 1000
        // The index limits added sugar. We only know total sugar, so take off the plants' share as a rough guess.
        let addedSugar = sugar * (1 - (plantShare ?? 0))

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

    /// One point for each limit passed. The margin hides rounding from the per-100 g sums.
    private static func points(_ value: Double, _ limits: [Double]) -> Int {
        limits.filter { value > $0 + 1e-9 }.count
    }

    private static func marks(_ value: Double, zeroAt: Double, fullAt: Double) -> Double {
        min(1, max(0, (value - zeroAt) / (fullAt - zeroAt)))
    }
}
