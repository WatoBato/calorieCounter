import Foundation

/// Where an item's nutrition numbers came from.
public enum NutritionSource: Codable, Equatable, Sendable {
    /// A USDA FoodData Central row.
    case usda(id: Int, name: String)
    /// Published by the restaurant or maker, or found on another site.
    case published(url: String)
    /// A packaged product found by barcode.
    case barcode(code: String, url: String)
    /// The model's own figure, when no source fitted.
    case modelEstimate
    /// Typed in by the user.
    case user
}

public struct MealItem: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var grams: Double
    public var gramsLow: Double
    public var gramsHigh: Double
    public var per100: Nutrients
    public var source: NutritionSource
    /// True for things the photo can't show, such as cooking oil or sugar in a sauce.
    public var isHidden: Bool
    /// One short line on how the amount was judged.
    public var reason: String

    public init(
        id: UUID = UUID(), name: String, grams: Double, gramsLow: Double, gramsHigh: Double, per100: Nutrients,
        source: NutritionSource, isHidden: Bool = false, reason: String = ""
    ) {
        self.id = id
        self.name = name
        self.grams = grams
        self.gramsLow = gramsLow
        self.gramsHigh = gramsHigh
        self.per100 = per100
        self.source = source
        self.isHidden = isHidden
        self.reason = reason
    }

    public var nutrients: Nutrients { per100.scaled(by: grams / 100) }
}

/// A fact found on the web about this place or product.
public struct ResearchFact: Codable, Equatable, Sendable {
    public var text: String
    public var url: String

    public init(text: String, url: String) {
        self.text = text
        self.url = url
    }
}

public struct Research: Codable, Equatable, Sendable {
    /// False when the place or the dish could not be found.
    public var isConfirmed: Bool
    public var summary: String
    public var facts: [ResearchFact]

    public init(isConfirmed: Bool, summary: String, facts: [ResearchFact]) {
        self.isConfirmed = isConfirmed
        self.summary = summary
        self.facts = facts
    }
}

/// Real sizes read from the photo before weights are judged.
public struct MeasuredScene: Codable, Equatable, Sendable {
    public struct MeasuredFood: Codable, Equatable, Sendable {
        public var name: String
        public var lengthCm, widthCm, heightCm: Double
        /// Share of the length x width x height box that is food.
        public var fillShare: Double
        public var volumeMl: Double { max(0, lengthCm * widthCm * heightCm * min(1, max(0, fillShare))) }
    }
    public var vesselWidthCm: Double?
    public var foods: [MeasuredFood]
}

extension Research {
    /// Drops facts whose link is not a web page.
    var onlyWebFacts: Research {
        var kept = self
        kept.facts.removeAll { !["http", "https"].contains(URL(string: $0.url)?.scheme?.lowercased()) }
        return kept
    }
}

extension MeasuredScene {
    /// Nil when nothing was measured, or a food would fill 100 litres.
    var plausible: MeasuredScene? {
        !foods.isEmpty && foods.allSatisfy { $0.volumeMl < 100_000 } ? self : nil
    }
}

public struct MealAnalysis: Codable, Equatable, Sendable {
    public var title: String
    public var items: [MealItem]
    /// Number of servings the items make up as shown. Editing it scales the label, not the items.
    public var servings: Double
    public var shareEaten: Double
    /// 0 to 1: how sure the model is about the whole meal.
    public var confidence: Double
    /// The one question whose answer would narrow the range the most, if any.
    public var question: String?
    public var research: Research?
    public var sizes: MeasuredScene?
    public var kind: HealthScore.Kind
    /// Share of the weight that is vegetables, fruit, beans or whole grains.
    public var plantShare: Double?

    public init(
        title: String, items: [MealItem], servings: Double = 1, shareEaten: Double = 1, confidence: Double,
        question: String? = nil, research: Research? = nil, sizes: MeasuredScene? = nil, kind: HealthScore.Kind = .food,
        plantShare: Double? = nil
    ) {
        self.title = title
        self.items = items
        self.servings = servings
        self.shareEaten = shareEaten
        self.confidence = confidence
        self.question = question
        self.research = research
        self.sizes = sizes
        self.kind = kind
        self.plantShare = plantShare
    }

    public var healthScore: HealthScore? {
        HealthScore.meal(items, plantShare: plantShare, kind: kind)
    }

    /// What the user ate.
    public var total: Nutrients {
        items.reduce(.zero) { $0 + $1.nutrients }.scaled(by: servings * shareEaten)
    }

    public var totalGrams: Double { items.reduce(0) { $0 + $1.grams } * servings * shareEaten }

    static let rangeWidening = 1.8

    /// Likely calorie range. Item errors partly cancel out, so half of each spread is added in
    /// quadrature and half in line, the middle ground between unrelated and fully linked errors.
    ///
    /// The model's own spreads are too narrow: on 120 tuning dishes they held the truth only about
    /// half the time. `rangeWidening` brings that to about 80%.
    public var kcalRange: ClosedRange<Double> {
        func spread(_ width: (MealItem) -> Double) -> Double {
            let widths = items.map { max(0, width($0)) * $0.per100.kcal / 100 }
            let linked = widths.reduce(0, +)
            let unrelated = widths.reduce(0) { $0 + $1 * $1 }.squareRoot()
            return Self.rangeWidening * (linked + unrelated) / 2 * servings * shareEaten
        }
        let middle = total.kcal
        let low = max(0, middle - spread { $0.grams - $0.gramsLow })
        // `low` first: a negative or NaN count of servings then gives 0...0, not a crash.
        return low...max(low, middle + spread { $0.gramsHigh - $0.grams })
    }
}
