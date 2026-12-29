import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Something in a crowd-sourced row that does not add up.
public enum ProductWarning: String, Codable, CaseIterable, Sendable {
    case noNutrition, energyMissing, energyRepaired, basisRepaired, energyMismatch, macroMissing, macrosImpossible, partOverWhole
    case sodiumImpossible, sodiumHigh, saltMismatch, microImpossible, servingInvalid, servingMismatch

    public var text: String {
        switch self {
        case .noNutrition: "This product has no usable nutrition facts. Scan the label instead."
        case .energyMissing: "Calories were missing, so they come from protein, carbs and fat."
        case .energyRepaired: "The listed calories could not be right, so they were corrected. Check the label."
        case .basisRepaired: "The row mixed values per serving with values per 100 g, so they were corrected. Check the label."
        case .energyMismatch: "Calories do not fit protein, carbs and fat. Check the label."
        case .macroMissing: "Protein, carbs or fat was missing. Check the label."
        case .macrosImpossible: "Protein, carbs and fat weigh more than the food, so they were left out. Scan the label instead."
        case .partOverWhole: "Sugar, fiber or a type of fat was more than the total it belongs to, so it was left out."
        case .sodiumImpossible: "Sodium was more than pure salt holds, so it was left out."
        case .sodiumHigh: "Sodium looks far too high. Check the label."
        case .saltMismatch: "Salt and sodium disagree, so sodium was left out."
        case .microImpossible: "A vitamin, mineral or cholesterol value was too high to be real, so it was left out."
        case .servingInvalid: "The serving size made no sense, so it was left out."
        case .servingMismatch: "The values per serving and per 100 g disagree. Check the label."
        }
    }
}

public struct Product: Codable, Equatable, Sendable {
    public var code: String
    public var name: String
    public var brand: String?
    /// Package size as printed, such as "18.12 oz".
    public var packageText: String?
    /// Grams, or millilitres when `isLiquid`.
    public var servingGrams: Double?
    /// Serving as printed, such as "1 cup (37 g)".
    public var servingText: String?
    /// The product is sold by volume, so `per100` is per 100 ml.
    public var isLiquid: Bool
    public var per100: Nutrients?
    public var perServing: Nutrients?
    public var imageUrl: URL?
    public var sourceUrl: URL
    public var warnings: [ProductWarning]
}

/// Looks barcodes up in Open Food Facts.
public struct ProductLookup: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private let transport: Transport

    public init(transport: @escaping Transport) {
        self.transport = transport
    }

    /// `nil` when no row exists. Throws `ModelError` when the service fails.
    public func product(for barcode: Barcode) async throws -> Product? {
        var firstFound: Product?
        for code in barcode.lookupCodes {
            guard let product = try await fetch(code) else { continue }
            if product.per100 != nil || product.perServing != nil { return product }
            firstFound = firstFound ?? product
        }
        return firstFound
    }

    static func request(for code: String) -> URLRequest {
        let fields = [
            "code", "product_name", "product_name_en", "generic_name", "brands", "quantity", "product_quantity",
            "product_quantity_unit", "serving_size", "serving_quantity", "serving_quantity_unit", "nutrition_data_per",
            "nutriments", "image_front_url",
        ]
        let url = "https://world.openfoodfacts.org/api/v2/product/\(code).json?fields=\(fields.joined(separator: ","))"
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 20)
        request.setValue("openCalorieTracker/0.1", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func fetch(_ code: String) async throws -> Product? {
        let (data, response) = try await transport(ProductLookup.request(for: code))
        switch response.statusCode {
        case 200: return try ProductLookup.product(from: data)
        case 404: return nil
        case 429:
            throw ModelError.rateLimited(retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init))
        default: throw ModelError.server(status: response.statusCode, message: "Open Food Facts did not answer.")
        }
    }

    static func product(from data: Data) throws -> Product? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ModelError.badAnswer("Open Food Facts sent something that is not JSON.")
        }
        guard number(root["status"]) == 1, let row = root["product"] as? [String: Any] else { return nil }
        return product(row: row, code: root["code"] as? String)
    }

    static func product(row: [String: Any], code: String? = nil) -> Product? {
        guard let code = code ?? row["code"] as? String,
              let sourceUrl = URL(string: "https://world.openfoodfacts.org/product/\(code)")
        else { return nil }
        let brand = text(row["brands"])?.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
        let isLiquid = row["nutrition_data_per"] as? String == "100ml"
            || [row["product_quantity_unit"], row["serving_quantity_unit"]].contains { $0 as? String == "ml" }
        let servingText = text(row["serving_size"])
        var facts = FactChecker(values: row["nutriments"] as? [String: Any] ?? [:], isLiquid: isLiquid)
        facts.checkServing(quantity: number(row["serving_quantity"]), text: servingText)
        let (per100, perServing) = facts.nutrients()

        return Product(
            code: code,
            name: text(row["product_name_en"]) ?? text(row["product_name"]) ?? text(row["generic_name"]) ?? brand ?? "Unnamed product",
            brand: brand, packageText: text(row["quantity"]), servingGrams: facts.servingGrams, servingText: servingText,
            isLiquid: isLiquid, per100: per100, perServing: perServing,
            imageUrl: (row["image_front_url"] as? String).flatMap(URL.init(string:)), sourceUrl: sourceUrl,
            warnings: facts.warnings)
    }

    /// Trimmed text with runs of white space folded, or `nil` if there is none.
    private static func text(_ value: Any?) -> String? {
        let words = (value as? String)?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
        return words.isEmpty ? nil : words
    }

    /// Open Food Facts sends numbers as numbers or as text.
    static func number(_ value: Any?) -> Double? {
        let number = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
        return number.flatMap { $0.isFinite ? $0 : nil }
    }
}

/// Reads one row's nutrition, drops what cannot be true and notes why.
private struct FactChecker {
    let values: [String: Any]
    let isLiquid: Bool
    var servingGrams: Double?
    private(set) var warnings: [ProductWarning] = []

    init(values: [String: Any], isLiquid: Bool) {
        self.values = values
        self.isLiquid = isLiquid
    }

    private mutating func warn(_ warning: ProductWarning) {
        if !warnings.contains(warning) { warnings.append(warning) }
    }

    // MARK: Serving

    mutating func checkServing(quantity: Double?, text: String?) {
        let printed = text.map(FactChecker.amounts(in:)) ?? []
        guard let grams = quantity ?? printed.first else { return }
        guard grams > 0, grams <= (isLiquid ? 1000 : 600) else { return warn(.servingInvalid) }
        servingGrams = grams
    }

    /// Every weight or volume in "1 cup (37 g)", in grams or millilitres.
    private static func amounts(in text: String) -> [Double] {
        text.lowercased().matches(of: /(\d+(?:[.,]\d+)?)\s*(g|gr|gram|grams|ml|cl)\b/).compactMap { match in
            Double(match.1.replacingOccurrences(of: ",", with: ".")).map { match.2 == "cl" ? $0 * 10 : $0 }
        }
    }

    // MARK: Nutrition

    mutating func nutrients() -> (per100: Nutrients?, perServing: Nutrients?) {
        if hasEnergyOrMacros("_100g") {
            guard let per100 = nutrients(suffix: "_100g", baseGrams: 100) else { return (nil, nil) }
            guard let servingGrams else { return (per100, nil) }
            if let listed = value("energy-kcal", "_serving"), let base = value("energy-kcal", "_100g"),
               abs(listed - base * servingGrams / 100) > max(5, 0.1 * listed) {
                warn(.servingMismatch)
            }
            return (per100, per100.scaled(by: servingGrams / 100))
        }
        guard hasEnergyOrMacros("_serving") else {
            warn(.noNutrition)
            return (nil, nil)
        }
        let perServing = nutrients(suffix: "_serving", baseGrams: servingGrams)
        return (servingGrams.flatMap { perServing?.scaled(by: 100 / $0) }, perServing)
    }

    private func hasEnergyOrMacros(_ suffix: String) -> Bool {
        ["energy-kcal", "energy-kj", "energy", "proteins", "carbohydrates", "carbohydrates-total", "fat"].contains { value($0, suffix) != nil }
    }

    private func value(_ key: String, _ suffix: String) -> Double? {
        ProductLookup.number(values[key + suffix]).flatMap { $0 >= 0 ? $0 : nil }
    }

    /// `baseGrams` is what the values describe: 100, or one serving, or unknown.
    private mutating func nutrients(suffix: String, baseGrams: Double?) -> Nutrients? {
        let share = (baseGrams ?? 100) / 100
        // Syrup and honey weigh up to 1.4 g per ml.
        let mass = (baseGrams ?? .infinity) * (isLiquid ? 1.4 : 1)
        // Labels round each value per serving, and that error grows when a small serving is scaled up to 100 g.
        let rounding = max(1, (baseGrams ?? 100) / (servingGrams ?? 100))

        guard case (var result, let scale)? = energyAndMacros(suffix: suffix, share: share, mass: mass, rounding: rounding) else { return nil }

        func part(_ key: String, of whole: Double) -> Double? {
            guard let part = value(key, suffix).map({ $0 * scale }) else { return nil }
            guard part <= whole + max(0.1 * whole, 0.5 * rounding) else {
                warn(.partOverWhole)
                return nil
            }
            return min(part, whole)
        }
        result.sugar = part("sugars", of: result.carbs)
        result.saturatedFat = part("saturated-fat", of: result.fat)
        result.transFat = part("trans-fat", of: result.fat)
        result.fiber = value("fiber", suffix).map { $0 * scale }
        // Nothing tells which column the minerals of a mixed-up row belong to.
        guard scale == 1 else { return result }

        /// `limit` is per 100 g, in the unit that `unitsPerGram` gives.
        func micro(_ key: String, unitsPerGram: Double, limit: Double) -> Double? {
            guard let amount = value(key, suffix).map({ $0 * unitsPerGram }) else { return nil }
            guard baseGrams == nil || amount <= limit * share else {
                warn(.microImpossible)
                return nil
            }
            return amount
        }
        // Limits sit above all but a few spices and supplements, and lower for drinks.
        result.cholesterol = micro("cholesterol", unitsPerGram: 1000, limit: 4000)
        result.potassium = micro("potassium", unitsPerGram: 1000, limit: isLiquid ? 1500 : 7000)
        result.calcium = micro("calcium", unitsPerGram: 1000, limit: isLiquid ? 1000 : 8000)
        result.iron = micro("iron", unitsPerGram: 1000, limit: isLiquid ? 30 : 200)
        result.vitaminD = micro("vitamin-d", unitsPerGram: 1_000_000, limit: 300)
        result.sodium = sodium(suffix: suffix, baseGrams: baseGrams)
        return result
    }

    /// `scale` is what the macros were multiplied by to fix a mixed-up row, else 1.
    private mutating func energyAndMacros(
        suffix: String, share: Double, mass: Double, rounding: Double
    ) -> (result: Nutrients, scale: Double)? {
        let protein = value("proteins", suffix), fat = value("fat", suffix)
        // US and Japanese rows often list only total carbs, with fiber counted in, as USDA data does.
        let carbs = value("carbohydrates-total", suffix).flatMap { $0 <= mass ? $0 : nil } ?? value("carbohydrates", suffix)
        var result = Nutrients(kcal: 0, protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0)
        guard result.protein + result.carbs + result.fat <= mass + 1.5 * rounding else {
            warn(.macrosImpossible)
            return nil
        }
        // Open Food Facts often works kJ out from the macros, so kJ cannot settle a dispute between kcal and macros.
        let listed = value("energy-kcal", suffix) ?? (value("energy-kj", suffix) ?? value("energy", suffix)).map { $0 / 4.184 }
        let most = 9.1 * mass + 10 * rounding

        guard protein != nil, carbs != nil, fat != nil else {
            guard let listed, listed <= most else {
                warn(.macroMissing)
                warn(.energyMissing)
                result.kcal = result.macroEnergy
                return (result, 1)
            }
            result.kcal = listed
            result.carbs = carbs ?? value("sugars", suffix) ?? 0
            result.fat = fat ?? value("saturated-fat", suffix) ?? 0
            let unexplained = listed - result.macroEnergy
            // Diet drinks often list only the zeros that matter.
            guard unexplained > 5 * share + 0.1 * listed else { return (result, 1) }
            warn(.macroMissing)
            switch (protein, carbs, fat) {
            case (nil, _?, _?): result.protein = unexplained / 4
            case (_?, nil, _?): result.carbs += unexplained / 4
            case (_?, _?, nil): result.fat += unexplained / 9
            default: break
            }
            return (result, 1)
        }

        guard let listed else {
            warn(.energyMissing)
            result.kcal = result.macroEnergy
            return (result, 1)
        }
        result.kcal = listed
        let fiber = value("fiber", suffix) ?? 0
        // Alcohol is percent by volume; ethanol weighs 0.789 g per ml and holds 7 kcal per g.
        let alcohol = min(100, value("alcohol", suffix) ?? 0) * 0.789 * share
        // US labels count fiber and sugar alcohols as carbs; EU labels list fiber apart, at 2 kcal per g.
        let low = max(0, result.macroEnergy - 4 * min(result.carbs, fiber + (value("polyols", suffix) ?? 0)))
        let high = result.macroEnergy + 2 * fiber + 7 * alcohol
        let slack = max(12 * share, 10 * rounding)
        func fits(_ kcal: Double) -> Bool { kcal >= 0.8 * low - slack && kcal <= 1.2 * high + slack }
        if fits(listed) { return (result, 1) }

        // Near zero, the repairs below would fit by chance.
        let canRepair = low > 30 * share
        if canRepair, suffix == "_100g", listed <= most, let servingShare = servingGrams.map({ $0 / 100 }),
           !(0.8...1.25).contains(servingShare) {
            let sum = result.protein + result.carbs + result.fat
            if fits(listed * servingShare), sum <= servingShare * mass + 1.5 {
                warn(.basisRepaired)
                result = result.scaled(by: 1 / servingShare)
                result.kcal = listed
                return (result, 1 / servingShare)
            }
            if fits(listed / servingShare), listed / servingShare <= most {
                warn(.basisRepaired)
                result.kcal = listed / servingShare
                return (result, 1)
            }
        }
        if canRepair, fits(listed / 4.184) {
            // Kilojoules typed in the calorie field.
            warn(.energyRepaired)
            result.kcal = listed / 4.184
        } else if listed > most {
            warn(.energyRepaired)
            result.kcal = result.macroEnergy
        } else {
            warn(.energyMismatch)
        }
        return (result, 1)
    }

    private mutating func sodium(suffix: String, baseGrams: Double?) -> Double? {
        let salt = value("salt", suffix).map { $0 * 1000 / 2.5 }
        guard let sodium = value("sodium", suffix).map({ $0 * 1000 }) ?? salt else { return nil }
        if let salt, abs(salt - sodium) > max(20, 0.2 * max(salt, sodium)) {
            warn(.saltMismatch)
            return nil
        }
        guard let baseGrams else { return sodium }
        // Table salt is 39.3% sodium; the rest is room for rounding.
        guard sodium <= 410 * baseGrams else {
            warn(.sodiumImpossible)
            return nil
        }
        // Only seasonings pass 4000 mg per 100 g, and few people eat 20 g of those. 4600 mg is twice the US daily limit.
        if let servingGrams, servingGrams >= 20 {
            let per100 = sodium * 100 / baseGrams
            if per100 > 4000 || per100 * servingGrams / 100 > 4600 { warn(.sodiumHigh) }
        }
        return sodium
    }
}
