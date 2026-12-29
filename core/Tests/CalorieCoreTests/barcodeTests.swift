import Foundation
import Testing
@testable import CalorieCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: Barcode

@Test(arguments: [
    ("4006381333931", Barcode.Kind.ean13, "4006381333931"),
    ("016000124950", .upcA, "0016000124950"),
    ("0016000124950", .upcA, "0016000124950"),
    ("96385074", .ean8, "96385074"),
    ("10012345678902", .gtin14, "0012345678905"),
    ("00027000612323", .gtin14, "0027000612323"),
])
func readsEachKind(text: String, kind: Barcode.Kind, lookup: String) throws {
    let barcode = try #require(Barcode(text))
    #expect(barcode.kind == kind)
    #expect(barcode.lookupCode == lookup)
}

/// One case for each way UPC-E drops zeros, picked by its last digit before the check digit.
@Test(arguments: [
    ("04252614", "0042100005264"), ("01234531", "0012300000451"), ("01234543", "0012340000053"),
    ("01234565", "0012345000065"), ("04963406", "0049000006346"),
])
func expandsUpcE(text: String, upcA: String) throws {
    let barcode = try #require(Barcode(text))
    #expect(barcode.kind == .upcE)
    #expect(barcode.lookupCodes == [upcA, text])
}

@Test(arguments: ["", "0000000000000", "4006381333932", "016000124951", "96385075", "1234567", "40063813339310", "https://a.co", "４００６x"])
func rejectsBadCodes(text: String) {
    #expect(Barcode(text) == nil)
}

@Test func ignoresSpacesAndReadsOtherDigits() {
    #expect(Barcode(" 0 16000-12495 0 ")?.digits == "016000124950")
    #expect(Barcode("٩٦٣٨٥٠٧٤")?.digits == "96385074")
}

// MARK: Real rows, trimmed (Open Food Facts, December 2026)

private let oreo = #"""
{"code":"0044000060237","status":1,"product":{"product_name":"OREO","brands":"Oreo","quantity":"18.12 oz","product_quantity_unit":"g",
"serving_size":"1 serving (34 g)","serving_quantity":34,"serving_quantity_unit":"g","nutrition_data_per":"100g",
"image_front_url":"https://images.openfoodfacts.org/images/products/004/400/006/0237/front_en.71.400.jpg",
"nutriments":{"calcium_100g":0.0294117647058824,"carbohydrates_100g":73.5294117647059,"cholesterol_100g":0,"energy-kcal_100g":470.588235294118,
"energy-kcal_serving":160,"energy-kj_100g":2085.29411764706,"energy_100g":2085.29411764706,"fat_100g":20.5882352941176,"fiber_100g":2.94117647058824,
"iron_100g":0.00294117647058824,"potassium_100g":0.147058823529412,"proteins_100g":2.94117647058824,"salt_100g":0.955882352941177,
"saturated-fat_100g":5.88235294117647,"sodium_100g":0.382352941176471,"sugars_100g":41.1764705882353,"trans-fat_100g":0}}}
"""#

private let nutella = #"""
{"code":"3017620422003","status":1,"product":{"product_name":"Nutella","brands":"Ferrero, Nutella","quantity":"400 g e","product_quantity_unit":"g",
"serving_quantity_unit":"g","nutrition_data_per":"100g","nutriments":{"carbohydrates_100g":57.5,"energy-kcal_100g":539,"energy-kj_100g":2252,
"energy_100g":2252,"fat_100g":30.9,"fiber_100g":0,"proteins_100g":6.3,"salt_100g":0.107,"saturated-fat_100g":10.6,"sodium_100g":0.0428,"sugars_100g":56.3}}}
"""#

private let cola = #"""
{"code":"0049000028904","status":1,"product":{"product_name":"Coca-Cola Original Taste Soda","brands":"Coca-Cola","quantity":"12 x 12 fl oz cans",
"product_quantity_unit":"ml","serving_size":"355ml","serving_quantity":355,"serving_quantity_unit":"ml","nutrition_data_per":"100ml",
"nutriments":{"carbohydrates_100g":10.9859154929577,"energy-kcal_100g":39.4366197183099,"energy-kcal_serving":140,"energy-kj_100g":186.760563380282,
"energy_100g":186.760563380282,"fat_100g":0,"proteins_100g":0,"salt_100g":0.0316901408450704,"saturated-fat_100g":0,"sodium_100g":0.0126760563380282,
"sugars_100g":10.9859154929577}}}
"""#

/// A real row with its kcal taken out: none of 2,200 rows we read had kJ alone. The label says 482 kcal.
private let crackersKjOnly = #"""
{"code":"5410041001204","status":1,"product":{"product_name":"Tuc Original","brands":"Mondelēz","quantity":"100 gram","product_quantity_unit":"g",
"serving_size":"30 gram","serving_quantity":"30","serving_quantity_unit":"g","nutrition_data_per":"100g","nutriments":{"energy-kj_100g":2002.3,
"energy_100g":2002.3,"carbohydrates_100g":67,"fat_100g":19,"fiber_100g":2.4,"proteins_100g":8.3,"salt_100g":1.7,"saturated-fat_100g":9,
"sodium_100g":0.669,"sugars_100g":7.1}}}
"""#

private let notFound = #"{"code":"0026200171753","status":0,"status_verbose":"product not found"}"#

/// Calories are per 100 g, but the macros are the label's values for one 39 g serving.
private let mixedCereal = #"""
{"code":"0041192106835","status":1,"product":{"product_name":"Special K Red Berries","brands":"Kellogg's","quantity":"38 oz","product_quantity_unit":"g",
"serving_size":"39g","serving_quantity":39,"serving_quantity_unit":"g","nutrition_data_per":"100g","nutriments":{"calcium_100g":0.01,
"carbohydrates-total_100g":34,"carbohydrates_100g":34,"energy-kcal_100g":358.97436,"energy-kcal_serving":140,"energy-kj_100g":700.43585,
"energy_100g":700.43585,"fat_100g":1.28205,"fiber_100g":3,"iron_100g":0.0108,"potassium_100g":0.08,"proteins_100g":3,"salt_100g":1.60256,
"saturated-fat_100g":0,"sodium_100g":0.64103,"sugars_100g":11}}}
"""#

/// Someone typed 1380 mg of sodium as 1380 g.
private let brokenSoup = #"""
{"code":"0051000290359","status":1,"product":{"product_name":"Spicy Chicken Noodle Soup","brands":"Campbell's","quantity":"435g","product_quantity_unit":"g",
"serving_size":"435g","serving_quantity":435,"serving_quantity_unit":"g","nutrition_data_per":"100g","nutriments":{"carbohydrates_100g":18,
"energy-kcal_100g":120,"energy-kcal_serving":522,"energy_100g":502,"fat_100g":3.5,"fiber_100g":1,"proteins_100g":5,"salt_100g":3450,
"saturated-fat_100g":1,"sodium_100g":1380,"sugars_100g":1}}}
"""#

private func transport(_ replies: [String: (status: Int, body: String)]) -> ProductLookup.Transport {
    { request in
        let code = request.url!.deletingPathExtension().lastPathComponent
        let reply = replies[code] ?? (404, notFound)
        return (Data(reply.body.utf8), HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: ["Retry-After": "30"])!)
    }
}

private func parse(_ json: String) throws -> Product {
    try #require(try ProductLookup.product(from: Data(json.utf8)))
}

private func isClose(_ value: Double?, _ expected: Double, within tolerance: Double = 0.01) -> Bool {
    value.map { abs($0 - expected) <= tolerance } ?? false
}

@Test func cleanRowMatchesItsLabel() throws {
    let product = try parse(oreo)
    #expect(product.warnings.isEmpty)
    #expect(product.brand == "Oreo")
    #expect(product.packageText == "18.12 oz")
    #expect(product.servingGrams == 34)
    #expect(product.servingText == "1 serving (34 g)")
    #expect(!product.isLiquid)
    #expect(product.sourceUrl.absoluteString == "https://world.openfoodfacts.org/product/0044000060237")
    #expect(product.imageUrl?.host == "images.openfoodfacts.org")
    let label = try #require(product.perServing)
    for (value, expected) in [
        (label.kcal, 160.0), (label.protein, 1), (label.carbs, 25), (label.fat, 7), (label.saturatedFat, 2), (label.fiber, 1),
        (label.sugar, 14), (label.sodium, 130), (label.potassium, 50), (label.calcium, 10), (label.iron, 1),
    ] {
        #expect(isClose(value, expected))
    }
    #expect(label.vitaminD == nil)
}

@Test func missingServingLeavesPer100() throws {
    let product = try parse(nutella)
    #expect(product.warnings.isEmpty)
    #expect(product.servingGrams == nil)
    #expect(product.perServing == nil)
    #expect(product.per100?.kcal == 539)
    #expect(isClose(product.per100?.sodium, 42.8))
}

@Test func drinkIsPer100Millilitres() throws {
    let product = try parse(cola)
    #expect(product.warnings.isEmpty)
    #expect(product.isLiquid)
    #expect(isClose(product.perServing?.kcal, 140))
    #expect(isClose(product.perServing?.sugar, 39))
    #expect(isClose(product.perServing?.sodium, 45))
}

@Test func kilojoulesFillMissingCalories() throws {
    let product = try parse(crackersKjOnly)
    #expect(product.warnings.isEmpty)
    #expect(isClose(product.per100?.kcal, 482, within: 5))
    #expect(product.servingGrams == 30)
}

@Test func mixedUpRowIsPutRight() throws {
    let product = try parse(mixedCereal)
    #expect(product.warnings == [.basisRepaired])
    let serving = try #require(product.perServing)
    #expect(isClose(serving.kcal, 140))
    #expect(isClose(serving.protein, 3))
    #expect(isClose(serving.carbs, 34))
    #expect(isClose(serving.sugar, 11))
    #expect(isClose(serving.fiber, 3))
    // 34 g in 39 g.
    #expect(isClose(product.per100?.carbs, 87.18))
    #expect(serving.sodium == nil)
}

@Test func impossibleSodiumIsDropped() throws {
    let product = try parse(brokenSoup)
    #expect(product.warnings == [.sodiumImpossible])
    #expect(product.per100?.sodium == nil)
    #expect(product.per100?.kcal == 120)
}

// MARK: Client

@Test func unknownCodeIsNil() async throws {
    let lookup = ProductLookup(transport: transport([:]))
    #expect(try await lookup.product(for: #require(Barcode("0026200171753"))) == nil)
}

@Test func upcEFallsBackToTheShortCode() async throws {
    let lookup = ProductLookup(transport: transport(["04963406": (200, cola)]))
    #expect(try await lookup.product(for: #require(Barcode("04963406")))?.isLiquid == true)
}

@Test func failuresThrow() async throws {
    let barcode = try #require(Barcode("3017620422003"))
    await #expect(throws: ModelError.rateLimited(retryAfter: 30)) {
        try await ProductLookup(transport: transport([barcode.lookupCode: (429, "")])).product(for: barcode)
    }
    await #expect(throws: ModelError.server(status: 503, message: "Open Food Facts did not answer.")) {
        try await ProductLookup(transport: transport([barcode.lookupCode: (503, "<html>")])).product(for: barcode)
    }
    await #expect(throws: ModelError.badAnswer("Open Food Facts sent something that is not JSON.")) {
        try await ProductLookup(transport: transport([barcode.lookupCode: (200, "<html>")])).product(for: barcode)
    }
}

@Test func requestNamesTheAppOnly() {
    let request = ProductLookup.request(for: "3017620422003")
    #expect(request.value(forHTTPHeaderField: "User-Agent") == "openCalorieTracker/0.1")
    #expect(request.url?.path == "/api/v2/product/3017620422003.json")
}

// MARK: Checks

private func product(serving: Double? = nil, servingText: String? = nil, unit: String = "g", _ nutriments: [String: Double]) throws -> Product {
    var row: [String: Any] = ["code": "1", "serving_quantity_unit": unit]
    row["serving_quantity"] = serving
    row["serving_size"] = servingText
    row["nutriments"] = Dictionary(uniqueKeysWithValues: nutriments.map { ($0.key.contains("_") ? $0.key : $0.key + "_100g", $0.value) })
    return try #require(ProductLookup.product(row: row))
}

private func bread(_ changes: [String: Double]) -> [String: Double] {
    ["energy-kcal": 250, "proteins": 9, "carbohydrates": 47, "fat": 3].merging(changes) { $1 }
}

@Test func vitaminDIsMicrograms() throws {
    // 4 micrograms in a 37 g serving.
    let nutrients = try product(serving: 37, bread(["vitamin-d": 1.08108e-05])).perServing
    #expect(isClose(nutrients?.vitaminD, 4))
}

@Test(arguments: [
    (["proteins": 40.0, "carbohydrates": 50, "fat": 30], ProductWarning.macrosImpossible),
    (["energy-kcal": 25], .energyMismatch),
    (["energy-kcal": 1046], .energyRepaired),
    (["sodium": 0.45, "salt": 0.45], .saltMismatch),
    (["sodium": 45, "salt": 112.5], .sodiumImpossible),
    (["sodium": 4.9], .sodiumHigh),
    (["sugars": 60], .partOverWhole),
    (["iron": 3.6], .microImpossible),
    (["energy-kcal_serving": 125], .servingMismatch),
])
func badValuesAreNoted(changes: [String: Double], warning: ProductWarning) throws {
    #expect(try product(serving: 30, bread([:])).warnings.isEmpty)
    #expect(try product(serving: 30, bread(changes)).warnings == [warning])
}

@Test func impossibleMacrosAreNotShown() throws {
    let broken = try product(serving: 30, bread(["carbohydrates": 256]))
    #expect(broken.per100 == nil && broken.perServing == nil)
}

@Test func kilojoulesInTheCalorieFieldAreConverted() throws {
    // 1046 kJ is 250 kcal.
    #expect(isClose(try product(bread(["energy-kcal": 1046])).per100?.kcal, 250))
}

@Test func bottleCaloriesAreSpreadOverTheBottle() throws {
    // A 295 ml juice drink with 140 kcal per bottle listed as per 100 ml. 140 / 2.95 = 47.5.
    let juice = try product(serving: 295, unit: "ml", ["energy-kcal": 140, "proteins": 0, "carbohydrates": 11.19, "fat": 0])
    #expect(juice.warnings == [.basisRepaired])
    #expect(isClose(juice.per100?.kcal, 47.46))
    #expect(isClose(juice.perServing?.carbs, 33.01))
}

/// Foods whose calories stray from 4-4-9 for good reasons.
@Test(arguments: [
    // Protein bar, US style: 25 g of the carbs are fiber.
    ["energy-kcal": 283.0, "proteins": 33.3, "carbohydrates": 38.3, "fat": 10, "fiber": 25],
    // Crispbread, EU style: fiber sits outside carbs.
    ["energy-kcal": 333, "proteins": 12, "carbohydrates": 47, "fat": 5, "fiber": 26],
    // Mints made of sugar alcohol at 2.4 kcal per g.
    ["energy-kcal": 235, "proteins": 0, "carbohydrates": 98, "fat": 0, "polyols": 97],
    // Wine, 13% alcohol.
    ["energy-kcal": 83, "proteins": 0.1, "carbohydrates": 2.6, "fat": 0, "alcohol": 13],
    ["energy-kcal": 1, "proteins": 0, "carbohydrates": 0, "fat": 0],
])
func honestLabelsPass(nutriments: [String: Double]) throws {
    #expect(try product(nutriments).warnings.isEmpty)
}

@Test func missingMacros() throws {
    // (118 - 4 * 1.6) / 4 = 27.9.
    let ketchup = try product(["energy-kcal": 118, "proteins": 1.6, "fat": 0])
    #expect(ketchup.warnings == [.macroMissing])
    #expect(isClose(ketchup.per100?.carbs, 27.9))
    #expect(try product(["energy-kcal": 0]).warnings.isEmpty)
    // Japanese and US rows often list total carbs only.
    #expect(try product(["energy-kcal": 536, "proteins": 7.3, "carbohydrates-total": 53.6, "fat": 31.8]).per100?.carbs == 53.6)
}

@Test func servingChecks() throws {
    #expect(try product(serving: 0, bread([:])).warnings == [.servingInvalid])
    #expect(try product(serving: 1100, bread([:])).servingGrams == nil)
    #expect(try product(servingText: "大さじ一杯18g", bread([:])).servingGrams == 18)
    #expect(try product(servingText: "33,5 cl", unit: "ml", bread([:])).servingGrams == 335)
    #expect(try product(servingText: "2", bread([:])).servingGrams == nil)
}

@Test func servingOnlyRowIsScaledTo100() throws {
    let bar = try product(serving: 50, ["energy-kcal_serving": 200, "proteins_serving": 10, "carbohydrates_serving": 22, "fat_serving": 8])
    #expect(bar.perServing?.kcal == 200)
    #expect(bar.per100?.protein == 20)
    #expect(bar.warnings.isEmpty)
}

@Test func emptyRowSaysSo() throws {
    let empty = try product(serving: 50, [:])
    #expect(empty.per100 == nil && empty.perServing == nil)
    #expect(empty.warnings == [.noNutrition])
}
