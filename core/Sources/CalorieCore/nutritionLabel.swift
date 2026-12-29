import Foundation

/// The rows of a nutrition label, in print order, ready to draw.
/// `Nutrients` has no added sugar field, so the US label's added sugars row is left out.
public struct NutritionLabel: Equatable, Sendable {
    public enum Rounding: Sendable {
        /// Round as the printed label must.
        case label
        /// Show up to two decimals. For totals, add up `Row.amount`, not the text.
        case exact
    }

    public enum Kind: Sendable {
        case title, servings, servingSize, amountHeading, calories, percentHeading, nutrient, vitaminOrMineral, footnote
    }

    public struct Row: Equatable, Identifiable, Sendable {
        public var id: String { name }
        public let kind: Kind
        public let name: String
        /// Never rounded. `nil` on heading rows and when not known.
        public let amount: Double?
        /// "12g", "<1g", or the serving size. "at least 12g" when some foods in the sum did not list it.
        /// `nil` on heading rows and when not known.
        public let amountText: String?
        /// `nil` when the nutrient has no Daily Value or the amount is not fully known.
        public let percentDailyValue: Int?
        public let indent: Int
        public let isBold: Bool
        /// False when the source did not give an amount. Show "not known", never 0.
        public let isKnown: Bool

        init(
            _ kind: Kind, _ name: String, amount: Double? = nil, text: String? = nil, percent: Int? = nil,
            indent: Int = 0, isBold: Bool = false, isKnown: Bool = true
        ) {
            self.kind = kind
            self.name = name
            self.amount = amount
            amountText = text
            percentDailyValue = percent
            self.indent = indent
            self.isBold = isBold
            self.isKnown = isKnown
        }
    }

    public let rows: [Row]

    // Order, bold and indents: 21 CFR 101.9(c), (d). Amounts: (c)(1)-(c)(7). Percents: (c)(8)(iii), (d)(7)(ii).
    // Daily Values: (c)(8)(iv), (c)(9), age 4 and up. Vitamin and mineral amounts: FDA guidance, fda.gov/media/117402.
    /// US Nutrition Facts. `nutrients` is for the amount named in `servingText`: one serving or a whole meal.
    /// Leave `servings` nil for a meal.
    public static func us(
        _ nutrients: Nutrients, servingText: String, servings: Double? = nil, rounding: Rounding = .label
    ) -> NutritionLabel {
        func row(
            _ name: String, _ amount: Double?, _ unit: String, _ detail: Nutrients.Detail? = nil, dailyValue: Double? = nil,
            indent: Int = 0, kind: Kind = .nutrient, rule: (Double) -> Double?
        ) -> Row {
            let isBold = indent == 0 && kind != .vitaminOrMineral
            let unknown = Row(kind, name, indent: indent, isBold: isBold, isKnown: false)
            guard let amount = usable(amount) else { return unknown }
            let shown = rounding == .exact ? amount : rule(amount)
            if let detail, nutrients.partial.contains(detail) {
                // "At least 0g" says nothing.
                guard let shown, number(shown) != "0" else { return unknown }
                return Row(kind, name, amount: amount, text: "at least " + number(shown) + unit, indent: indent, isBold: isBold)
            }
            let percent = dailyValue.map { dailyValue in
                // The rule allows the shown or the true amount. Use the true one, but never print "0g 2%".
                let percent = shown == 0 ? 0 : clean(amount / dailyValue * 100)
                let step = rounding == .exact || kind == .nutrient ? 1.0 : percent <= 10 ? 2 : percent <= 50 ? 5 : 10
                return Int(nearest(step, percent))
            }
            let text = shown.map { number($0) + unit } ?? (unit == "mg" ? "<5mg" : "<1g")
            return Row(kind, name, amount: amount, text: text, percent: percent, indent: indent, isBold: isBold)
        }
        func calories(_ amount: Double) -> Double { amount < 5 ? 0 : nearest(amount <= 50 ? 5 : 10, amount) }
        func fat(_ amount: Double) -> Double { amount < 0.5 ? 0 : nearest(amount < 5 ? 0.5 : 1, amount) }
        func cholesterol(_ amount: Double) -> Double? { amount < 2 ? 0 : amount < 5 ? nil : nearest(5, amount) }
        func sodium(_ amount: Double) -> Double { amount < 5 ? 0 : nearest(amount <= 140 ? 5 : 10, amount) }
        func grams(_ amount: Double) -> Double? { amount < 0.5 ? 0 : amount < 1 ? nil : nearest(1, amount) }
        func tenths(_ amount: Double) -> Double { nearest(0.1, amount) }
        func tens(_ amount: Double) -> Double { nearest(10, amount) }

        let n = nutrients
        var rows = [Row(.title, "Nutrition Facts", isBold: true)]
        if let servings = usable(servings), servings > 0 {
            rows.append(Row(.servings, servingsText(servings, rounding)))
        }
        rows += [
            Row(.servingSize, "Serving size", text: servingText, isBold: true),
            Row(.amountHeading, "Amount per serving", isBold: true),
            row("Calories", n.kcal, "", kind: .calories, rule: calories),
            Row(.percentHeading, "% Daily Value*", isBold: true),
            row("Total Fat", n.fat, "g", dailyValue: 78, rule: fat),
            row("Saturated Fat", n.saturatedFat, "g", .saturatedFat, dailyValue: 20, indent: 1, rule: fat),
            row("Trans Fat", n.transFat, "g", .transFat, indent: 1, rule: fat),
            row("Cholesterol", n.cholesterol, "mg", .cholesterol, dailyValue: 300, rule: cholesterol),
            row("Sodium", n.sodium, "mg", .sodium, dailyValue: 2300, rule: sodium),
            row("Total Carbohydrate", n.carbs, "g", dailyValue: 275, rule: grams),
            row("Dietary Fiber", n.fiber, "g", .fiber, dailyValue: 28, indent: 1, rule: grams),
            row("Total Sugars", n.sugar, "g", .sugar, indent: 1, rule: grams),
            // No percent: it needs a protein quality score, (c)(7)(ii), which we do not have.
            row("Protein", n.protein, "g", rule: grams),
            row("Vitamin D", n.vitaminD, "mcg", .vitaminD, dailyValue: 20, kind: .vitaminOrMineral, rule: tenths),
            row("Calcium", n.calcium, "mg", .calcium, dailyValue: 1300, kind: .vitaminOrMineral, rule: tens),
            row("Iron", n.iron, "mg", .iron, dailyValue: 18, kind: .vitaminOrMineral, rule: tenths),
            row("Potassium", n.potassium, "mg", .potassium, dailyValue: 4700, kind: .vitaminOrMineral, rule: tens),
            Row(.footnote, "* Share of an adult's Daily Value, based on 2,000 calories a day."),
        ]
        return NutritionLabel(rows: rows)
    }

    // Order: Regulation (EU) 1169/2011, Annex XV. Salt: Annex I. Rounding: Commission tolerance guidance (2012), table 3.
    /// EU table per 100 g. `nutrients` is for `grams` of food.
    public static func eu(_ nutrients: Nutrients, grams: Double = 100, rounding: Rounding = .label) -> NutritionLabel {
        func row(
            _ name: String, _ amount: Double?, _ detail: Nutrients.Detail? = nil, indent: Int = 0, traceLimit: Double = 0.5,
            fineStep: Double = 0.1, coarseFrom: Double = 10
        ) -> Row {
            let unknown = Row(.nutrient, name, indent: indent, isKnown: false)
            guard let amount = usable(amount) else { return unknown }
            var text: String
            if rounding == .exact || amount == 0 {
                text = number(amount)
            } else if amount <= traceLimit {
                text = "<\(traceLimit)"
            } else {
                text = number(nearest(amount < coarseFrom ? fineStep : fineStep * 10, amount))
            }
            if let detail, nutrients.partial.contains(detail) {
                guard text != "0", !text.hasPrefix("<") else { return unknown }
                text = "at least " + text
            }
            return Row(.nutrient, name, amount: amount, text: text + " g", indent: indent)
        }
        let n = nutrients.scaled(by: 100 / grams)
        // Not the Annex XIV factors: they need alcohol, which `Nutrients` lacks.
        let energy = usable(n.kcal)
        let energyText = energy.map { kcal in
            [(kcal * 4.184, "kJ"), (kcal, "kcal")]
                .map { number(rounding == .exact ? $0 : nearest(1, $0)) + " " + $1 }.joined(separator: " / ")
        }
        // EU carbohydrate leaves out fibre; `Nutrients.carbs` counts it.
        let fibre = n.partial.contains(.fiber) ? nil : n.fiber
        let carbs = usable(n.carbs).map { max(0, $0 - (usable(fibre) ?? 0)) }
        return NutritionLabel(rows: [
            Row(.title, "Nutrition", isBold: true),
            Row(.amountHeading, "Per 100 g", isBold: true),
            Row(.calories, "Energy", amount: energy, text: energyText, isKnown: energy != nil),
            row("Fat", n.fat),
            row("of which saturates", n.saturatedFat, .saturatedFat, indent: 1, traceLimit: 0.1),
            row(fibre == nil ? "Carbohydrate, with any fibre" : "Carbohydrate", carbs),
            row("of which sugars", n.sugar, .sugar, indent: 1),
            row("Fibre", n.fiber, .fiber),
            row("Protein", n.protein),
            row("Salt", n.sodium.map { $0 * 2.5 / 1000 }, .sodium, traceLimit: 0.0125, fineStep: 0.01, coarseFrom: 1),
        ])
    }

    /// One row per line, for sharing.
    public var plainText: String {
        rows.map { row in
            let value = row.isKnown ? row.amountText : "not known"
            let percent = row.percentDailyValue.map { "\($0)%" }
            return String(repeating: "  ", count: row.indent) + [row.name, value, percent].compactMap { $0 }.joined(separator: " ")
        }.joined(separator: "\n")
    }

    /// 21 CFR 101.9(b)(8): whole numbers, but halves from 2 to 5, with "about" when rounded.
    private static func servingsText(_ servings: Double, _ rounding: Rounding) -> String {
        let shown = rounding == .exact ? servings : max(1, nearest((2...5).contains(servings) ? 0.5 : 1, servings))
        return (shown == servings ? "" : "about ") + number(shown) + (shown == 1 ? " serving" : " servings") + " per container"
    }

    /// Drops amounts that make no sense: negative, infinite or not a number.
    private static func usable(_ amount: Double?) -> Double? {
        amount.flatMap { (0...1e9).contains($0) ? clean($0) : nil }
    }

    /// Clears binary noise, so 0.29 x 500 counts as 145 and rounds up.
    private static func clean(_ value: Double) -> Double { (value * 1e6).rounded() / 1e6 }

    /// Halves round up.
    private static func nearest(_ step: Double, _ value: Double) -> Double { clean(value / step).rounded() * step }

    private static func number(_ value: Double) -> String {
        let value = (value * 100).rounded() / 100
        return value == value.rounded() ? String(Int(value)) : String(value)
    }
}
