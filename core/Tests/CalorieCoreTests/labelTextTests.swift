import Foundation
import Testing
@testable import CalorieCore

/// Lines as text recognition gives them: each cell of a table on its own, with the place where it starts.
private func lines(_ rows: [[(Double, String)]], height: Double = 0.02, slope: Double = 0) -> [LabelText.Line] {
    rows.enumerated().flatMap { index, cells in
        cells.map { x, text in
            LabelText.Line(text, x: x, y: 0.1 + Double(index) * height * 1.3 + slope * x, width: Double(text.count) * height * 0.45, height: height, slope: slope)
        }
    }
}

/// One line for each row of text.
private func lines(_ text: String) -> [LabelText.Line] { lines(text.split(separator: "\n").map { [(0.05, String($0))] }) }

private func expect(
    _ reading: LabelReading?, _ basis: LabelReading.Basis, serving: Double? = nil, kcal: Double?, protein: Double?, carbs: Double?, fat: Double?,
    saturated: Double? = nil, sugar: Double? = nil, fiber: Double? = nil, sodium: Double? = nil, unsure: Set<LabelReading.Figure> = [],
    at place: SourceLocation = #_sourceLocation
) {
    guard let reading else { Issue.record("No panel found", sourceLocation: place); return }
    #expect(reading.basis == basis, sourceLocation: place)
    let wanted: [LabelReading.Figure: Double?] = [
        .servingAmount: serving, .kcal: kcal, .protein: protein, .carbs: carbs, .fat: fat, .saturatedFat: saturated, .sugar: sugar, .fiber: fiber, .sodiumMg: sodium,
    ]
    for (figure, value) in wanted {
        let found = reading[figure]
        #expect(found.map { ($0 * 100).rounded() / 100 } == value, "\(figure)", sourceLocation: place)
    }
    #expect(Set(reading.unsure) == Set(unsure.map(\.rawValue)), sourceLocation: place)
}

// MARK: United States

private let usPanel: [[(Double, String)]] = [
    [(0.1, "Nutrition Facts")],
    [(0.1, "8 servings per container")],
    [(0.1, "Serving size"), (0.55, "2/3 cup (55g)")],
    [(0.1, "Amount per serving")],
    [(0.1, "Calories"), (0.7, "230")],
    [(0.6, "% Daily Value*")],
    [(0.1, "Total Fat 8g"), (0.72, "10%")],
    [(0.14, "Saturated Fat 1g"), (0.73, "5%")],
    [(0.14, "Trans Fat 0g")],
    [(0.1, "Cholesterol 0mg"), (0.73, "0%")],
    [(0.1, "Sodium 160mg"), (0.73, "7%")],
    [(0.1, "Total Carbohydrate 37g"), (0.72, "13%")],
    [(0.14, "Dietary Fiber 4g"), (0.72, "14%")],
    [(0.14, "Total Sugars 12g")],
    [(0.18, "Includes 10g Added Sugars"), (0.72, "20%")],
    [(0.1, "Protein 3g")],
    [(0.1, "Vitamin D 2mcg"), (0.72, "10%")],
    [(0.1, "Calcium 260mg"), (0.72, "20%")],
    [(0.1, "* The % Daily Value (DV) tells you how much a nutrient in a")],
    [(0.1, "serving of food contributes to a daily diet. 2,000 calories a")],
    [(0.1, "day is used for general nutrition advice.")],
]

@Test func readsUsPanel() {
    let reading = LabelText.reading(lines(usPanel))
    expect(reading, .serving, serving: 55, kcal: 230, protein: 3, carbs: 37, fat: 8, saturated: 1, sugar: 12, fiber: 4, sodium: 160)
    #expect(reading?.servingText == "2/3 cup (55g)")
}

@Test func readsPanelInPhotoHeldAtAnAngle() {
    for slope in [-0.12, 0.12] {
        expect(LabelText.reading(lines(usPanel, slope: slope)), .serving, serving: 55, kcal: 230, protein: 3, carbs: 37, fat: 8, saturated: 1, sugar: 12, fiber: 4, sodium: 160)
    }
}

@Test func readsWrongLettersAndLostSpaces() {
    expect(LabelText.reading(lines([
        [(0.1, "Nutrltion Facts")],
        [(0.1, "Servlng size"), (0.55, "1 bar (4Og)")],
        [(0.1, "Ca1ories"), (0.7, "l7O")],
        [(0.1, "Tota1 Fat7g"), (0.72, "9%")],
        [(0.14, "SaturatedFatOg"), (0.73, "O%")],
        [(0.1, "Cholestero1 Omg"), (0.73, "0%")],
        [(0.1, "Sodlum l05mg"), (0.73, "5%")],
        [(0.1, "TotalCarbohydrate 22g"), (0.72, "8%")],
        [(0.14, "Dietary Fiber <1g"), (0.72, "3%")],
        [(0.14, "Total Sugars 1Og")],
        [(0.18, "lncludes 8g Added Sugars"), (0.72, "16%")],
        [(0.1, "Proteln 4g")],
    ])), .serving, serving: 40, kcal: 170, protein: 4, carbs: 22, fat: 7, saturated: 0, sugar: 10, fiber: 1, sodium: 105)
}

/// Per serving and per container, each with its percentages.
@Test func takesTheFirstOfTwoColumns() {
    expect(LabelText.reading(lines([
        [(0.1, "2 servings per container")],
        [(0.1, "Serving size"), (0.6, "1 cup (255g)")],
        [(0.4, "Per serving"), (0.7, "Per container")],
        [(0.1, "Calories"), (0.42, "220"), (0.72, "440")],
        [(0.52, "% DV*"), (0.82, "% DV*")],
        [(0.1, "Total Fat"), (0.42, "5g"), (0.52, "6%"), (0.72, "10g"), (0.82, "13%")],
        [(0.12, "Saturated Fat"), (0.42, "2g"), (0.52, "10%"), (0.72, "4g"), (0.82, "20%")],
        [(0.1, "Sodium"), (0.42, "240mg"), (0.52, "10%"), (0.72, "480mg"), (0.82, "21%")],
        [(0.1, "Total Carb."), (0.42, "35g"), (0.52, "13%"), (0.72, "70g"), (0.82, "25%")],
        // The first figure could not be read. The second must not take its place.
        [(0.12, "Dietary Fiber"), (0.52, "21%"), (0.72, "12g"), (0.82, "43%")],
        [(0.12, "Total Sugars"), (0.42, "7g"), (0.72, "14g")],
        [(0.1, "Protein"), (0.42, "9g"), (0.72, "18g")],
    ])), .serving, serving: 255, kcal: 220, protein: 9, carbs: 35, fat: 5, saturated: 2, sugar: 7, sodium: 240)
}

@Test func readsPanelPrintedAsRunningText() {
    expect(LabelText.reading(lines("""
        Nutrition Facts Servings: 12, Serv. size: 1 mint (2g),
        Amount per serving: Calories 5, Total Fat 0g (0% DV),
        Sat. Fat 0g (0% DV), Trans Fat 0g, Sodium 0mg (0% DV), Total Carb.
        2g (1% DV), Fiber 0g (0% DV), Total Sugars 2g (Incl. 2g Added
        Sugars, 4% DV), Protein 0g, Vit. D (0% DV), Calcium (0% DV)
        """)), .serving, serving: 2, kcal: 5, protein: 0, carbs: 2, fat: 0, saturated: 0, sugar: 2, fiber: 0, sodium: 0)
}

@Test func readsPanelInTwoHalves() {
    expect(LabelText.reading(lines([
        [(0.05, "Nutrition Facts"), (0.4, "Amount/serving"), (0.6, "%DV"), (0.68, "Amount/serving"), (0.92, "%DV")],
        [(0.05, "2 servings per container"), (0.4, "Total Fat 1.5g"), (0.6, "2%"), (0.68, "Total Carb. 36g"), (0.92, "13%")],
        [(0.05, "Serving size 3 oz (85g)"), (0.4, "Sat. Fat 0.5g"), (0.6, "3%"), (0.68, "Fiber 2g"), (0.92, "7%")],
        [(0.05, "Calories 170"), (0.4, "Trans Fat 0g"), (0.68, "Total Sugars 1g")],
        [(0.05, "per serving"), (0.4, "Sodium 280mg"), (0.6, "12%"), (0.68, "Protein 4g")],
    ])), .serving, serving: 85, kcal: 170, protein: 4, carbs: 36, fat: 1.5, saturated: 0.5, sugar: 1, fiber: 2, sodium: 280)
}

/// The panel until 2020, with calories from fat and a table of daily needs that must not count.
@Test func leavesOutDailyNeeds() {
    expect(LabelText.reading(lines("""
        Serving Size 1 cup (228g)
        Calories 250 Calories from Fat 110
        Total Fat 12g 18%
        Saturated Fat 3g 15%
        Sodium 470mg 20%
        Total Carbohydrate 31g 10%
        Protein 5g
        Calories: 2,000 2,500
        Total Fat Less than 65g 80g
        Dietary Fiber 25g 30g
        Calories per gram: Fat 9 Carbohydrate 4 Protein 4
        """)), .serving, serving: 228, kcal: 250, protein: 5, carbs: 31, fat: 12, saturated: 3, sodium: 470)
}

@Test func readsCanadianPanelInTwoLanguages() {
    expect(LabelText.reading(lines([
        [(0.1, "Nutrition Facts / Valeur nutritive")],
        [(0.1, "Per 1 cup (250 mL) / par 1 tasse (250 mL)")],
        [(0.1, "Calories 110"), (0.6, "% Daily Value* / % valeur quotidienne*")],
        [(0.1, "Fat / Lipides 0 g"), (0.8, "0 %")],
        [(0.14, "Saturated / saturés 0 g"), (0.8, "0 %")],
        [(0.14, "+ Trans / trans 0 g")],
        [(0.1, "Carbohydrate / Glucides 26 g")],
        [(0.14, "Fibre / Fibres 0 g"), (0.8, "0 %")],
        [(0.14, "Sugars / Sucres 22 g"), (0.8, "22 %")],
        [(0.1, "Protein / Protéines 2 g")],
        [(0.1, "Sodium 0 mg"), (0.8, "0 %")],
        [(0.1, "Potassium 450 mg"), (0.8, "10 %")],
    ])), .serving, serving: 250, kcal: 110, protein: 2, carbs: 26, fat: 0, saturated: 0, sugar: 22, fiber: 0, sodium: 0)
}

// MARK: Europe and beyond

@Test func readsBritishTableWithThreeColumns() {
    expect(LabelText.reading(lines([
        [(0.05, "Typical values"), (0.45, "per 100g"), (0.62, "per 30g serving"), (0.88, "%RI*")],
        [(0.05, "Energy"), (0.45, "1,640kJ"), (0.65, "492kJ")],
        [(0.45, "390kcal"), (0.65, "117kcal"), (0.88, "6%")],
        [(0.05, "Fat"), (0.45, "7.0g"), (0.65, "2.1g"), (0.88, "3%")],
        [(0.05, "of which saturates"), (0.45, "1.2g"), (0.65, "0.4g"), (0.88, "2%")],
        [(0.05, "Carbohydrate"), (0.45, "66g"), (0.65, "20g"), (0.88, "8%")],
        [(0.05, "of which sugars"), (0.45, "15g"), (0.65, "4.5g"), (0.88, "5%")],
        [(0.05, "Fibre"), (0.45, "9.0g"), (0.65, "2.7g")],
        [(0.05, "Protein"), (0.45, "11g"), (0.65, "3.3g"), (0.88, "7%")],
        [(0.05, "Salt"), (0.45, "0.75g"), (0.65, "0.23g"), (0.88, "4%")],
        [(0.05, "*Reference intake of an average adult (8400kJ/2000kcal)")],
    ])), .per100g, serving: 30, kcal: 390, protein: 11, carbs: 66, fat: 7, saturated: 1.2, sugar: 15, fiber: 9, sodium: 300)
}

@Test func findsTheColumnPer100gBehindTheServing() {
    expect(LabelText.reading(lines([
        [(0.05, "Servings per package: 3")],
        [(0.05, "Serving size: 150 g")],
        [(0.45, "Quantity per"), (0.75, "Quantity per")],
        [(0.45, "Serving"), (0.75, "100 g")],
        [(0.05, "Energy"), (0.45, "608 kJ"), (0.75, "405 kJ")],
        [(0.05, "Protein"), (0.45, "4.2 g"), (0.75, "2.8 g")],
        [(0.05, "Fat, total"), (0.45, "7.4 g"), (0.75, "4.9 g")],
        [(0.05, "- saturated"), (0.45, "4.5 g"), (0.75, "3.0 g")],
        [(0.05, "Carbohydrate"), (0.45, "18.6 g"), (0.75, "12.4 g")],
        [(0.05, "- sugars"), (0.45, "18.6 g"), (0.75, "12.4 g")],
        [(0.05, "Sodium"), (0.45, "90 mg"), (0.75, "60 mg")],
    ])), .per100g, serving: 150, kcal: 97, protein: 2.8, carbs: 12.4, fat: 4.9, saturated: 3, sugar: 12.4, sodium: 60)
}

@Test func readsGermanTable() {
    expect(LabelText.reading(lines([
        [(0.05, "Nährwertinformationen"), (0.5, "pro 100 g"), (0.72, "pro Portion (25 g)")],
        [(0.05, "Brennwert"), (0.5, "2.252 kJ /"), (0.72, "563 kJ /")],
        [(0.5, "539 kcal"), (0.72, "135 kcal")],
        [(0.05, "Fett"), (0.5, "30,9 g"), (0.72, "7,7 g")],
        [(0.05, "davon gesättigte Fettsäuren"), (0.5, "10,6 g"), (0.72, "2,7 g")],
        [(0.05, "Kohlenhydrate"), (0.5, "57,5 g"), (0.72, "14,4 g")],
        [(0.05, "davon Zucker"), (0.5, "56,3 g"), (0.72, "14,1 g")],
        [(0.05, "Eiweiß"), (0.5, "6,3 g"), (0.72, "1,6 g")],
        [(0.05, "Salz"), (0.5, "0,107 g"), (0.72, "0,027 g")],
    ])), .per100g, serving: 25, kcal: 539, protein: 6.3, carbs: 57.5, fat: 30.9, saturated: 10.6, sugar: 56.3, sodium: 42.8)
}

@Test func readsEuropeanPanelPrintedAsRunningText() {
    expect(LabelText.reading(lines("""
        Nährwerte pro 100 g: Energie 1498 kJ (353 kcal), Fett 1,5 g, davon gesättigte
        Fettsäuren 0,3 g, Kohlenhydrate 71 g, davon Zucker 3,2 g, Eiweiß 12 g, Salz 0,01 g.
        """)), .per100g, kcal: 353, protein: 12, carbs: 71, fat: 1.5, saturated: 0.3, sugar: 3.2, sodium: 4)
}

/// Text recognition can run the cells of a row together. Then only their order tells the columns apart.
@Test func readsTableWithCellsRunTogether() {
    expect(LabelText.reading(lines("""
        Typical values per 100g per 30g serving %RI*
        Energy 1640kJ 390kcal 492kJ 117kcal 6%
        Fat 7.0g 2.1g 3%
        of which saturates 1.2g 0.4g 2%
        Carbohydrate 66g 20g 8%
        of which sugars 15g 4.5g 5%
        Protein 11g 3.3g 7%
        Salt 0.75g 0.23g 4%
        """)), .per100g, serving: 30, kcal: 390, protein: 11, carbs: 66, fat: 7, saturated: 1.2, sugar: 15, sodium: 300)
}

@Test func readsFrenchTableWithUnitsBesideTheNames() {
    expect(LabelText.reading(lines([
        [(0.05, "Valeurs nutritionnelles moyennes"), (0.7, "pour 100 ml")],
        [(0.05, "Énergie (kJ/kcal)"), (0.7, "190/45")],
        [(0.05, "Matières grasses (g)"), (0.7, "< 0,5")],
        [(0.05, "dont acides gras saturés (g)"), (0.7, "0,1")],
        [(0.05, "Glucides (g)"), (0.7, "10")],
        [(0.05, "dont sucres (g)"), (0.7, "8,9")],
        [(0.05, "Protéines (g)"), (0.7, "0,7")],
        [(0.05, "Sel (g)"), (0.7, "0,01")],
    ])), .per100ml, kcal: 45, protein: 0.7, carbs: 10, fat: 0.5, saturated: 0.1, sugar: 8.9, sodium: 4)
}

@Test func readsSpanishAndItalianTables() {
    expect(LabelText.reading(lines("""
        Información nutricional por 100 g
        Valor energético 1 046 kJ/250 kcal
        Grasas 9,5 g
        de las cuales saturadas 1,4 g
        Hidratos de carbono 32 g
        de los cuales azúcares 2,1 g
        Fibra alimentaria 3,5 g
        Proteínas 7,9 g
        Sal 1,2 g
        """)), .per100g, kcal: 250, protein: 7.9, carbs: 32, fat: 9.5, saturated: 1.4, sugar: 2.1, fiber: 3.5, sodium: 480)
    expect(LabelText.reading(lines("""
        Valori nutrizionali medi per 100 g
        Energia 1521 kJ 359 kcal
        Grassi 2,0 g
        di cui acidi grassi saturi 0,5 g
        Carboidrati 71 g
        di cui zuccheri 3,5 g
        Fibre 3,0 g
        Proteine 13 g
        Sale 0,013 g
        """)), .per100g, kcal: 359, protein: 13, carbs: 71, fat: 2, saturated: 0.5, sugar: 3.5, fiber: 3, sodium: 5.2)
}

/// Names in several languages over two lines, with the figure half way between them.
@Test func readsTableInManyLanguages() {
    var panel = lines("""
        Nutrition Information / Nährwerte / Valeurs nutritionnelles
        Energy / Energie / Énergie
        Fat / Fett / Matières grasses / Vetten
        of which saturates / davon gesättigte
        Fettsäuren / dont acides gras saturés
        Carbohydrate / Kohlenhydrate / Glucides
        of which sugars / davon Zucker /
        dont sucres / waarvan suikers
        Protein / Eiweiß / Protéines / Eiwitten
        Salt / Salz / Sel / Zout
        """)
    for (row, text) in [(0, "/100g"), (1, "2431 kJ / 588 kcal"), (2, "48,1 g"), (3.5, "29,0 g"), (5, "21,2 g"), (6.5, "12,8 g"), (8, "10,5 g"), (9, "0,02 g")] {
        panel.append(LabelText.Line(text, x: 0.75, y: 0.1 + row * 0.026, width: 0.1, height: 0.02))
    }
    expect(LabelText.reading(panel), .per100g, kcal: 588, protein: 10.5, carbs: 21.2, fat: 48.1, saturated: 29, sugar: 12.8, sodium: 8)
}

// MARK: Noise and nonsense

/// As read from a real photo, where each "g" of the figures turned into a 9 or a comma got lost.
@Test func mendsUnitsReadAsDigits() {
    expect(LabelText.reading([
        LabelText.Line("Pro/Pour", x: 0.750, y: 0.060, width: 0.186, height: 0.060),
        LabelText.Line("DurchschnittlicheNahnwerte", x: 0.032, y: 0.077, width: 0.594, height: 0.057, slope: -0.02),
        LabelText.Line("100g", x: 0.822, y: 0.123, width: 0.128, height: 0.068, slope: 0.08),
        LabelText.Line("Energie/Energie", x: 0.030, y: 0.232, width: 0.327, height: 0.076, slope: -0.02),
        LabelText.Line("2177kJ/", x: 0.766, y: 0.222, width: 0.176, height: 0.061, slope: -0.03),
        LabelText.Line("521kcal", x: 0.770, y: 0.291, width: 0.174, height: 0.065, slope: -0.04),
        LabelText.Line("29,0g", x: 0.815, y: 0.375, width: 0.134, height: 0.073, slope: 0.05),
        LabelText.Line("Fett/Matieresgrasses", x: 0.034, y: 0.400, width: 0.437, height: 0.057, slope: -0.01),
        LabelText.Line("davon gesattigtefettsiuren", x: 0.051, y: 0.472, width: 0.593, height: 0.070, slope: -0.03),
        LabelText.Line("12,79", x: 0.818, y: 0.513, width: 0.139, height: 0.077, slope: 0.08),
        LabelText.Line("dontacidesgrassatures", x: 0.053, y: 0.544, width: 0.489, height: 0.067, slope: -0.02),
        LabelText.Line("589g", x: 0.820, y: 0.605, width: 0.139, height: 0.068, slope: 0.08),
        LabelText.Line("Kohlenhydrate/Gluddes", x: 0.039, y: 0.634, width: 0.487, height: 0.062, slope: -0.03),
        LabelText.Line("488g", x: 0.820, y: 0.679, width: 0.141, height: 0.071, slope: 0.08),
        LabelText.Line("davon Zucker/dontsuaes", x: 0.058, y: 0.706, width: 0.516, height: 0.059, slope: -0.02),
        LabelText.Line("6.0g", x: 0.847, y: 0.770, width: 0.117, height: 0.075, slope: 0.07),
        LabelText.Line("EiweiB/Proteines", x: 0.046, y: 0.797, width: 0.344, height: 0.060, slope: -0.01),
        LabelText.Line("0,27g", x: 0.822, y: 0.866, width: 0.150, height: 0.072, slope: 0.07),
        LabelText.Line("Salz/Sel", x: 0.039, y: 0.888, width: 0.172, height: 0.065),
    ]), .per100g, kcal: 521, protein: 6, carbs: 58.9, fat: 29, saturated: 12.7, sugar: 48.8, sodium: 108, unsure: [.carbs, .sugar, .saturatedFat])
}

@Test func marksFiguresThatDoNotAddUp() throws {
    // 4 x 3 + 4 x 37 + 9 x 8 = 232, not 730.
    let wrong = usPanel.map { $0.map { ($0.0, $0.1 == "230" ? "730" : $0.1) } }
    #expect(try Set(#require(LabelText.reading(lines(wrong))).unsure) == ["kcal", "protein", "carbs", "fat"])
    let joules = "per 100 g\nEnergy 1046 kJ / 280 kcal\nFat 10 g\nCarbohydrate 30 g\nProtein 10 g"
    #expect(LabelText.reading(lines(joules))?.unsure == ["kcal"])
    var faint = lines(usPanel)
    faint[try #require(faint.firstIndex { $0.text == "Sodium 160mg" })].confidence = 0.3
    #expect(LabelText.reading(faint)?.unsure == ["sodiumMg"])
}

@Test func leavesOutWhatIsNotThere() {
    let covered = usPanel.filter { !$0[0].1.hasPrefix("Protein") && !$0[0].1.hasPrefix("Sodium") }
    let reading = LabelText.reading(lines(covered))
    #expect(reading?.protein == nil && reading?.sodiumMg == nil && reading?.per100 == nil)
    #expect(reading?.kcal == 230 && reading?.carbs == 37)
}

@Test func findsNoPanelInOtherText() {
    #expect(LabelText.reading([]) == nil)
    #expect(LabelText.reading(lines("""
        LUNCH MENU
        Grilled chicken salad 640 calories $12.50
        Fat fries with sea salt $5
        Sugar free lemonade 16 oz $3
        """)) == nil)
    #expect(LabelText.reading(lines("""
        Ingredients: whole wheat flour, water, sugar, palm fat (2%), yeast,
        salt, protein. Store below 25 C. Net weight 500 g. Best before 12 05 27
        """)) == nil)
}

@Test func survivesStrangeText() {
    for text in ["", " ", "g", "%", "1", "99999999999999999999 g", "1.2.3,4 g fat", "Fat 0000009", "ﬃ ½ ٣٤ 🥑 fat 9g", "calories calories 1,", "per 100 g"] {
        _ = LabelText.reading([LabelText.Line(text, x: 0, y: 0, width: 0, height: 0), LabelText.Line(text, x: 1, y: 0, width: 0, height: 0)])
    }
}

@Test func typedPanelStartsEmpty() {
    var reading = LabelReading(basis: .per100g)
    #expect(LabelReading.Figure.allCases.allSatisfy { reading[$0] == nil })
    for figure in [LabelReading.Figure.kcal, .protein, .carbs, .fat] { reading[figure] = 10 }
    #expect(reading.per100 == Nutrients(kcal: 10, protein: 10, carbs: 10, fat: 10))
}
