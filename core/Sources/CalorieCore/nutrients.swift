import Foundation

/// Nutrition for some amount of food. Energy in kcal; protein, carbs, fats, fiber and sugar in grams;
/// cholesterol, sodium, potassium, calcium and iron in milligrams; vitamin D in micrograms.
/// `nil` means the source did not say, which is not the same as zero.
public struct Nutrients: Codable, Equatable, Sendable {
    public var kcal: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double
    public var fiber: Double?
    public var sugar: Double?
    public var saturatedFat: Double?
    public var transFat: Double?
    public var cholesterol: Double?
    public var sodium: Double?
    public var potassium: Double?
    public var calcium: Double?
    public var iron: Double?
    public var vitaminD: Double?

    public init(
        kcal: Double, protein: Double, carbs: Double, fat: Double, fiber: Double? = nil, sugar: Double? = nil,
        saturatedFat: Double? = nil, transFat: Double? = nil, cholesterol: Double? = nil, sodium: Double? = nil,
        potassium: Double? = nil, calcium: Double? = nil, iron: Double? = nil, vitaminD: Double? = nil
    ) {
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.fiber = fiber
        self.sugar = sugar
        self.saturatedFat = saturatedFat
        self.transFat = transFat
        self.cholesterol = cholesterol
        self.sodium = sodium
        self.potassium = potassium
        self.calcium = calcium
        self.iron = iron
        self.vitaminD = vitaminD
    }

    public static let zero = Nutrients(kcal: 0, protein: 0, carbs: 0, fat: 0)

    /// Energy worked out from the macros with the general 4-4-9 factors.
    public var macroEnergy: Double { 4 * protein + 4 * carbs + 9 * fat }

    public func scaled(by factor: Double) -> Nutrients {
        Nutrients(
            kcal: kcal * factor, protein: protein * factor, carbs: carbs * factor, fat: fat * factor,
            fiber: fiber.map { $0 * factor }, sugar: sugar.map { $0 * factor },
            saturatedFat: saturatedFat.map { $0 * factor }, transFat: transFat.map { $0 * factor },
            cholesterol: cholesterol.map { $0 * factor }, sodium: sodium.map { $0 * factor },
            potassium: potassium.map { $0 * factor }, calcium: calcium.map { $0 * factor },
            iron: iron.map { $0 * factor }, vitaminD: vitaminD.map { $0 * factor })
    }

    public static func + (left: Nutrients, right: Nutrients) -> Nutrients {
        func sum(_ a: Double?, _ b: Double?) -> Double? { a == nil && b == nil ? nil : (a ?? 0) + (b ?? 0) }
        return Nutrients(
            kcal: left.kcal + right.kcal, protein: left.protein + right.protein, carbs: left.carbs + right.carbs,
            fat: left.fat + right.fat, fiber: sum(left.fiber, right.fiber), sugar: sum(left.sugar, right.sugar),
            saturatedFat: sum(left.saturatedFat, right.saturatedFat), transFat: sum(left.transFat, right.transFat),
            cholesterol: sum(left.cholesterol, right.cholesterol), sodium: sum(left.sodium, right.sodium),
            potassium: sum(left.potassium, right.potassium), calcium: sum(left.calcium, right.calcium),
            iron: sum(left.iron, right.iron), vitaminD: sum(left.vitaminD, right.vitaminD))
    }
}
