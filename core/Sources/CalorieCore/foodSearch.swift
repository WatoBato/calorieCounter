import Foundation

/// One row in search: a meal logged before, a food on the user's list, or a USDA food.
public struct FoodChoice: Equatable, Identifiable, Sendable {
    public let id: String
    public let meal: MealAnalysis
    /// "1 cup", when the food has a usual portion.
    public var portion: String?
    public var photo: String?
    public var origin = LoggedMeal.Origin.saved
    /// The entry on the user's list, when the row comes from there.
    public var saved: SavedFood?

    public init(_ logged: LoggedMeal) {
        id = logged.id.uuidString
        meal = logged.meal
        photo = logged.photo
        origin = logged.origin
    }

    public init(_ saved: SavedFood) {
        id = saved.id.uuidString
        meal = saved.meal
        photo = saved.photo
        self.saved = saved
    }

    /// One portion, or 100 g when the table has none.
    public init(_ food: Food) {
        id = "usda\(food.id)"
        // The table's usual portion of many drinks is one fluid ounce, a sip. A cup is eight.
        let isSip = food.shortPortion == "1 fl oz"
        portion = isSip ? "1 cup" : food.shortPortion
        meal = MealAnalysis(
            name: food.shortName, grams: food.portionGrams.map { isSip ? 8 * $0 : $0 } ?? 100, per100: food.per100,
            source: .usda(id: food.id, name: food.name))
        origin = .search
    }
}

extension Sequence<FoodChoice> {
    /// Drops rows whose title came earlier.
    public var eachTitleOnce: [FoodChoice] {
        var titles: Set<String> = []
        return filter { titles.insert($0.meal.title.lowercased()).inserted }
    }
}

extension Diary {
    /// The user's foods and past meals whose title holds every word of the query.
    /// Their list comes first, because they may have corrected a food after they logged it.
    public func foods(matching query: String) -> [FoodChoice] {
        let words = query.split { !$0.isLetter && !$0.isNumber }
        guard !words.isEmpty else { return [] }
        let known = about.saved.map { FoodChoice($0) } + recentMeals(limit: .max).map { FoodChoice($0) }
        return known.filter { food in words.allSatisfy { food.meal.title.localizedStandardContains($0) } }.eachTitleOnce
    }
}

extension FoodDatabase {
    /// `search` while the user types. When nothing fits, the last word stands for the commonest one that starts with it: "yog" is yogurt.
    public func search(typed query: String, limit: Int) -> [Food] {
        let found = search(query, limit: limit)
        guard found.isEmpty, query.last?.isLetter == true, let last = query.split(whereSeparator: { !$0.isLetter }).last, last.count > 2
        else { return found }
        let start = last.lowercased()
        var counts: [Substring: Int] = [:]
        for food in foods {
            for word in food.name.lowercased().split(whereSeparator: { !$0.isLetter }) where word.hasPrefix(start) { counts[word, default: 0] += 1 }
        }
        guard let word = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return [] }
        return search(String(query[..<last.startIndex] + word), limit: limit)
    }
}

extension Food {
    /// The USDA name without its notes: "Cheese, cheddar (Includes foods for USDA's Food Distribution Program)" is "Cheese, cheddar".
    /// Short notes and brands stay. "NFS" and "NS as to" mean "not specified".
    public var shortName: String { Self.withoutNotes(name) }

    /// "1 cup" for "1.0 cup (8 fl oz)".
    var shortPortion: String? {
        guard let portionName, portionName.first?.isNumber == true else { return nil }
        return Self.withoutNotes(portionName)
            .replacing(pattern: #"\s*\([^)]*\)?|, any (size|cut)|reference (?=serving)"#, with: "")
            .replacing(pattern: #"^(\d+)\.0\b"#, with: "$1")
    }

    private static func withoutNotes(_ text: String) -> String {
        text.replacing(pattern: #"\s*\(((?i:include)[^)]*|[^A-Z)][^)]{29,})\)"#, with: "")
            .replacing(pattern: #",\s+(NFS\b|NS as to (light, heavy, or half and half|fresh, smoked or cured|[^,]*))"#, with: "")
            .replacing(pattern: #"(\s*,)+"#, with: ",")
            .replacing(pattern: #"\s+"#, with: " ")
            .trimmingCharacters(in: [" ", ","])
    }
}

private extension String {
    func replacing(pattern: String, with text: String) -> String { replacingOccurrences(of: pattern, with: text, options: .regularExpression) }
}

/// A food that the user types in, with the amounts for one serving.
public struct TypedFood: Equatable, Sendable {
    public var name = ""
    public var grams, kcal, protein, carbs, fat, fiber, sugar, saturatedFat, sodium: Double?
    /// Not on the form. A drink stays a drink.
    private var kind = HealthScore.Kind.food

    public init() {}

    public init(_ meal: MealAnalysis) {
        let total = meal.total
        name = meal.title
        kind = meal.kind
        (grams, kcal, protein, carbs, fat) = (meal.totalGrams, total.kcal, total.protein, total.carbs, total.fat)
        (fiber, sugar, saturatedFat, sodium) = (total.fiber, total.sugar, total.saturatedFat, total.sodium)
    }

    /// Nil until there is a name, a weight and calories. Protein, carbs and fat count as zero when left out, the rest as not known.
    public var meal: MealAnalysis? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let amounts = [kcal, protein, carbs, fat, fiber, sugar, saturatedFat, sodium].compactMap { $0 }
        guard !name.isEmpty, let grams, let kcal, grams > 0, (amounts + [grams]).allSatisfy((0...100_000).contains) else { return nil }
        let serving = Nutrients(
            kcal: kcal, protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0,
            fiber: fiber, sugar: sugar, saturatedFat: saturatedFat, sodium: sodium)
        return MealAnalysis(name: name, grams: grams, per100: serving.scaled(by: 100 / grams), source: .user, kind: kind)
    }
}

extension MealAnalysis {
    /// The items as eaten, to put in another meal.
    public var eatenItems: [MealItem] {
        items.map { item in
            var eaten = item
            eaten.id = UUID()
            for weight in [\MealItem.grams, \.gramsLow, \.gramsHigh] { eaten[keyPath: weight] *= servings * shareEaten }
            return eaten
        }
    }
}
