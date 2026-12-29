import Testing
@testable import CalorieCore

private func usRow(_ name: String, _ nutrients: Nutrients, _ rounding: NutritionLabel.Rounding = .label) throws -> NutritionLabel.Row {
    try #require(NutritionLabel.us(nutrients, servingText: "1 cup", rounding: rounding).rows.first { $0.name == name })
}

private func euText(_ name: String, _ nutrients: Nutrients, grams: Double = 100) throws -> String? {
    try #require(NutritionLabel.eu(nutrients, grams: grams).rows.first { $0.name == name }).amountText
}

// Expected values below come from the wording of 21 CFR 101.9(c), worked out by hand.

@Test(arguments: [(0.0, "0"), (4, "0"), (4.9, "0"), (5, "5"), (47, "45"), (47.5, "50"), (50, "50"), (54, "50"), (55, "60"), (234, "230")])
func caloriesRound(kcal: Double, text: String) throws {
    #expect(try usRow("Calories", Nutrients(kcal: kcal, protein: 0, carbs: 0, fat: 0)).amountText == text)
}

@Test(arguments: [(0.0, "0g"), (0.4, "0g"), (0.5, "0.5g"), (0.74, "0.5g"), (0.75, "1g"), (4.6, "4.5g"), (4.9, "5g"), (5, "5g"), (5.4, "5g"), (5.5, "6g")])
func fatsRound(grams: Double, text: String) throws {
    let food = Nutrients(kcal: 0, protein: 0, carbs: 0, fat: grams, saturatedFat: grams, transFat: grams)
    for name in ["Total Fat", "Saturated Fat", "Trans Fat"] {
        #expect(try usRow(name, food).amountText == text)
    }
}

@Test(arguments: [(1.9, "0mg"), (2, "<5mg"), (4.9, "<5mg"), (5, "5mg"), (7.4, "5mg"), (7.5, "10mg"), (186, "185mg")])
func cholesterolRounds(milligrams: Double, text: String) throws {
    #expect(try usRow("Cholesterol", Nutrients(kcal: 0, protein: 0, carbs: 0, fat: 0, cholesterol: milligrams)).amountText == text)
}

@Test(arguments: [(4.0, "0mg"), (5, "5mg"), (137, "135mg"), (140, "140mg"), (141, "140mg"), (145, "150mg"), (0.29 * 500, "150mg"), (1204, "1200mg")])
func sodiumRounds(milligrams: Double, text: String) throws {
    #expect(try usRow("Sodium", Nutrients(kcal: 0, protein: 0, carbs: 0, fat: 0, sodium: milligrams)).amountText == text)
}

@Test(arguments: [(0.4, "0g"), (0.5, "<1g"), (0.9, "<1g"), (1, "1g"), (1.4, "1g"), (1.5, "2g"), (36.6, "37g")])
func carbsAndProteinRound(grams: Double, text: String) throws {
    let food = Nutrients(kcal: 0, protein: grams, carbs: grams, fat: 0, fiber: grams, sugar: grams)
    for name in ["Total Carbohydrate", "Dietary Fiber", "Total Sugars", "Protein"] {
        #expect(try usRow(name, food).amountText == text)
    }
}

/// Calcium's Daily Value is 1,300 mg, so 13 mg is 1%.
@Test(arguments: [(0.9, 0), (1, 2), (2.9, 2), (3, 4), (10, 10), (12, 10), (12.5, 15), (50, 50), (54, 50), (55, 60), (134, 130)])
func mineralPercentsRound(percent: Double, shown: Int) throws {
    #expect(try usRow("Calcium", Nutrients(kcal: 0, protein: 0, carbs: 0, fat: 0, calcium: 13 * percent)).percentDailyValue == shown)
}

/// Amounts and percents printed on FDA's sample label. Potassium there is 235 mg; FDA guidance now rounds to 10 mg.
@Test func matchesTheSampleLabel() {
    let food = Nutrients(
        kcal: 230, protein: 3, carbs: 37, fat: 8, fiber: 4, sugar: 12, saturatedFat: 1, transFat: 0, cholesterol: 0,
        sodium: 160, potassium: 235, calcium: 260, iron: 8, vitaminD: 2)
    #expect(NutritionLabel.us(food, servingText: "2/3 cup (55g)", servings: 8).plainText == """
        Nutrition Facts
        8 servings per container
        Serving size 2/3 cup (55g)
        Amount per serving
        Calories 230
        % Daily Value*
        Total Fat 8g 10%
          Saturated Fat 1g 5%
          Trans Fat 0g
        Cholesterol 0mg 0%
        Sodium 160mg 7%
        Total Carbohydrate 37g 13%
          Dietary Fiber 4g 14%
          Total Sugars 12g
        Protein 3g
        Vitamin D 2mcg 10%
        Calcium 260mg 20%
        Iron 8mg 45%
        Potassium 240mg 6%
        * Share of an adult's Daily Value, based on 2,000 calories a day.
        """)
}

@Test func unknownIsNeverZero() throws {
    let label = NutritionLabel.us(Nutrients(kcal: 100, protein: 1, carbs: 2, fat: 3), servingText: "1 bar")
    let unknown = label.rows.filter { !$0.isKnown }
    #expect(unknown.map(\.name) == [
        "Saturated Fat", "Trans Fat", "Cholesterol", "Sodium", "Dietary Fiber", "Total Sugars",
        "Vitamin D", "Calcium", "Iron", "Potassium",
    ])
    #expect(unknown.allSatisfy { $0.amount == nil && $0.amountText == nil && $0.percentDailyValue == nil })
    #expect(label.plainText.contains("\nIron not known\n"))
    #expect(!label.rows.contains { $0.name.contains("Added") })
    #expect(try !usRow("Calories", Nutrients(kcal: .nan, protein: 0, carbs: 0, fat: -1)).isKnown)
}

@Test func boldNamesFollowTheRule() {
    let rows = NutritionLabel.us(.zero, servingText: "1 cup").rows
    #expect(rows.filter(\.isBold).map(\.name) == [
        "Nutrition Facts", "Serving size", "Amount per serving", "Calories", "% Daily Value*",
        "Total Fat", "Cholesterol", "Sodium", "Total Carbohydrate", "Protein",
    ])
}

@Test func zeroAmountHasZeroPercent() throws {
    // 0.4 g is 2% of 20 g, but the label prints 0g.
    #expect(try usRow("Saturated Fat", Nutrients(kcal: 4, protein: 0, carbs: 0, fat: 0.4, saturatedFat: 0.4)).percentDailyValue == 0)
}

@Test func exactKeepsTheNumbers() throws {
    let food = Nutrients(kcal: 47.26, protein: 0.4, carbs: 0, fat: 0.4, sodium: 141, calcium: 91)
    #expect(try usRow("Calories", food, .exact).amountText == "47.26")
    #expect(try usRow("Protein", food, .exact).amountText == "0.4g")
    #expect(try usRow("Sodium", food, .exact).amountText == "141mg")
    #expect(try usRow("Calcium", food, .exact).percentDailyValue == 7)
    #expect(try usRow("Calories", food).amount == 47.26)
}

/// 21 CFR 101.9(b)(8).
@Test(arguments: [
    (1.0, "1 serving per container"), (1.4, "about 1 serving per container"), (2.2, "about 2 servings per container"),
    (3.4, "about 3.5 servings per container"), (3.5, "3.5 servings per container"), (7.6, "about 8 servings per container"),
])
func servingsRound(servings: Double, text: String) {
    #expect(NutritionLabel.us(.zero, servingText: "1 cup", servings: servings).rows[1].name == text)
}

@Test func euTablePer100g() {
    // 50 g of food, so every amount doubles. 120 kcal x 4.184 = 502.08 kJ. 400 mg sodium x 2.5 = 1 g salt.
    let food = Nutrients(kcal: 60, protein: 0.2, carbs: 6.5, fat: 2.32, fiber: 1, saturatedFat: 0.04, sodium: 200)
    #expect(NutritionLabel.eu(food, grams: 50).plainText == """
        Nutrition
        Per 100 g
        Energy 502 kJ / 120 kcal
        Fat 4.6 g
          of which saturates <0.1 g
        Carbohydrate 11 g
          of which sugars not known
        Fibre 2 g
        Protein <0.5 g
        Salt 1 g
        """)
}

@Test(arguments: [(0.0, "0 g"), (5, "<0.0125 g"), (10, "0.03 g"), (300, "0.75 g"), (500, "1.3 g")])
func euSaltRounds(sodium: Double, text: String) throws {
    #expect(try euText("Salt", Nutrients(kcal: 0, protein: 0, carbs: 0, fat: 0, sodium: sodium)) == text)
}

@Test func euCarbohydrateSaysWhenFibreIsUnknown() throws {
    #expect(try euText("Carbohydrate, with any fibre", Nutrients(kcal: 40, protein: 0, carbs: 9.96, fat: 0)) == "10 g")
}

@Test func euTableForNoWeightIsNotKnown() {
    let rows = NutritionLabel.eu(Nutrients(kcal: 60, protein: 1, carbs: 6, fat: 2, fiber: 1), grams: 0).rows
    #expect(rows.dropFirst(2).allSatisfy { !$0.isKnown })
}

/// 200 g of beans with no fiber figure, then 20 g of lettuce at 1.3 g fiber and 0 mg cholesterol per 100 g.
@Test func aPartlyKnownSumIsAFloorNotATotal() throws {
    let beans = Nutrients(kcal: 180, protein: 12, carbs: 40, fat: 1, sodium: 400)
    let lettuce = Nutrients(kcal: 3, protein: 0.3, carbs: 0.6, fat: 0, fiber: 0.26, cholesterol: 0, sodium: 5.6, potassium: 39)
    let meal = beans + lettuce
    // 0.26 g rounds to 0 and "at least 0g" says nothing.
    for name in ["Dietary Fiber", "Cholesterol"] {
        let row = try usRow(name, meal)
        #expect(!row.isKnown && row.amountText == nil && row.percentDailyValue == nil)
    }
    let potassium = try usRow("Potassium", meal)
    #expect(potassium.amountText == "at least 40mg")
    #expect(potassium.amount == 39)
    #expect(potassium.isKnown && potassium.percentDailyValue == nil)
    #expect(try usRow("Sodium", meal).amountText == "410mg")
    #expect(try usRow("Sodium", meal).percentDailyValue == 18)
    #expect(try usRow("Dietary Fiber", meal, .exact).amountText == "at least 0.26g")
}

@Test func aPartlyKnownSumNeverSaysAtLeastLessThan() throws {
    let unknown = Nutrients(kcal: 100, protein: 1, carbs: 20, fat: 0)
    let some = Nutrients(kcal: 10, protein: 0, carbs: 2, fat: 0, fiber: 0.7, cholesterol: 3)
    #expect(try !usRow("Dietary Fiber", unknown + some).isKnown)
    #expect(try !usRow("Cholesterol", unknown + some).isKnown)
}

@Test func euTableShowsAFloorToo() throws {
    // 100 g in all: 460 mg of known sodium is 1.15 g salt. Fibre is partly known, so it stays in the carbohydrate.
    let meal = Nutrients(kcal: 100, protein: 1, carbs: 20, fat: 0)
        + Nutrients(kcal: 50, protein: 1, carbs: 10, fat: 0, fiber: 3, sugar: 0, sodium: 460)
    #expect(try euText("Salt", meal) == "at least 1.2 g")
    #expect(try euText("Fibre", meal) == "at least 3 g")
    #expect(try euText("Carbohydrate, with any fibre", meal) == "30 g")
    #expect(try euText("of which sugars", meal) == nil)
}
