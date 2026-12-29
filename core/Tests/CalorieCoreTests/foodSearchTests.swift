import Foundation
import Testing
@testable import CalorieCore

private func food(_ name: String, portion: String? = nil, grams: Double? = nil) -> Food {
    Food(id: 1, name: name, source: "sr", per100: Nutrients(kcal: 50, protein: 1, carbs: 12, fat: 0), portionName: portion, portionGrams: grams)
}
private func meal(_ title: String, kcal: Double = 100) -> MealAnalysis {
    MealAnalysis(name: title, grams: 200, per100: Nutrients(kcal: kcal, protein: 1, carbs: 2, fat: 3), source: .modelEstimate)
}
private let calendar = Calendar(identifier: .gregorian)

@Test(arguments: [
    ("Apples, raw, with skin", "Apples, raw, with skin"),
    ("Pears, raw, bartlett (Includes foods for USDA's Food Distribution Program)", "Pears, raw, bartlett"),
    ("Fruit cocktail, (peach and pineapple and pear and grape and cherry), canned, water pack", "Fruit cocktail, canned, water pack"),
    ("Lettuce, iceberg (includes crisphead types), raw", "Lettuce, iceberg, raw"),
    ("Milk, reduced fat (2%)", "Milk, reduced fat (2%)"),
    ("Breakfast bar (General Mills Nature Valley Crunchy Granola Bar)", "Breakfast bar (General Mills Nature Valley Crunchy Granola Bar)"),
    ("Yogurt, Greek, NS as to type of milk, plain", "Yogurt, Greek, plain"),
    ("Cream, NS as to light, heavy, or half and half", "Cream"),
    ("Bread, NFS", "Bread"),
    ("Glaze, NFSMI Recipe No. C-32", "Glaze, NFSMI Recipe No. C-32"),
    ("Meat with gravy,  NS as to type of meat,", "Meat with gravy"),
])
func usdaNamesLoseTheirNotes(name: String, short: String) { #expect(food(name).shortName == short) }

@Test(arguments: [
    ("1.0 cup (8 fl oz)", "1 cup"), ("1 fl oz (no ice)", "1 fl oz"), ("0.5 cup slices", "0.5 cup slices"), ("10.0 strips", "10 strips"),
    ("1.0 potato large (3\" to 4-1/4\" dia.", "1 potato large"), ("1 piece, NFS", "1 piece"), ("1 slice, any size", "1 slice"),
    ("1.0 reference serving", "1 serving"), ("1 5.3 oz container", "1 5.3 oz container"), ("Guideline amount on regular sandwich", nil),
] as [(String, String?)])
func portionsReadWell(name: String, short: String?) { #expect(food("Milk", portion: name, grams: 30).shortPortion == short) }

@Test func aUsdaFoodIsLoggedByThePortion() {
    let cup = FoodChoice(food("Milk, NFS", portion: "1.0 cup", grams: 244))
    #expect(cup.meal.title == "Milk")
    #expect(cup.portion == "1 cup")
    #expect(cup.meal.total.kcal == 122)
    #expect(cup.meal.items[0].source == .usda(id: 1, name: "Milk, NFS"))
    #expect(FoodChoice(food("Quinoa, puffed")).meal.totalGrams == 100)
    #expect(FoodDatabase.bundled.foods.allSatisfy { !$0.shortName.isEmpty && $0.shortPortion?.isEmpty != true })
}

@Test func aHalfTypedWordFindsFoods() {
    let table = FoodDatabase.bundled
    for (typed, whole) in [("yog", "yogurt"), ("Banan", "banana"), ("avoc", "avocado"), ("2 strawb", "2 strawberries"), ("rice", "rice")] {
        #expect(table.search(typed: typed, limit: 5) == table.search(whole, limit: 5), "\(typed)")
    }
    for typed in ["", "yo", "zzzq", "yog1"] { #expect(table.search(typed: typed, limit: 5).isEmpty, "\(typed)") }
}

@Test func theUsersFoodsAreFoundByEveryWord() {
    var diary = Diary()
    for (index, title) in ["Greek yogurt", "Crème brûlée", "Oats with yogurt", "greek yogurt"].enumerated() {
        diary.log(LoggedMeal(date: Date(timeIntervalSince1970: Double(index) * 86_400), calendar: calendar, origin: .barcode, meal: meal(title)))
    }
    #expect(diary.foods(matching: "yog").map(\.meal.title) == ["greek yogurt", "Oats with yogurt"])
    #expect(diary.foods(matching: "yogurt, gre").map(\.meal.title) == ["greek yogurt"])
    #expect(diary.foods(matching: "creme brulee").count == 1)
    #expect(diary.foods(matching: "soup").isEmpty)
    #expect(diary.foods(matching: " , ").isEmpty)

    // The user's own version wins over what they logged.
    let own = SavedFood(meal: meal("Greek yogurt", kcal: 90), isOwn: true)
    diary.about.saved = [own]
    let found = diary.foods(matching: "greek")
    #expect(found.map(\.saved) == [own])
    #expect(diary.foods(matching: "yogurt").map(\.origin) == [.saved, .barcode])
}

@Test func aTypedFoodNeedsANameAWeightAndCalories() throws {
    var typed = TypedFood()
    #expect(typed.meal == nil)
    (typed.name, typed.grams, typed.kcal) = (" Granola ", 50, 230)
    let plain = try #require(typed.meal)
    #expect(plain.title == "Granola")
    #expect(abs(plain.total.kcal - 230) < 1e-9)
    #expect(plain.total.protein == 0)
    #expect(plain.total.fiber == nil)

    (typed.protein, typed.fiber, typed.sodium) = (6, 4, 120)
    let full = TypedFood(try #require(typed.meal))
    #expect(full.name == "Granola")
    #expect(full.grams == 50)
    #expect(abs(full.sodium! - 120) < 1e-9)
    #expect(full.sugar == nil)
    var juice = try #require(typed.meal)
    juice.kind = .drink
    #expect(TypedFood(juice).meal?.kind == .drink)

    for wrong in [0, -5, .nan, .infinity] {
        typed.grams = wrong
        #expect(typed.meal == nil)
    }
    (typed.grams, typed.name) = (50, "  ")
    #expect(typed.meal == nil)
}

@Test func aMealPutInAnotherKeepsWhatWasEaten() {
    var half = meal("Soup")
    (half.servings, half.shareEaten) = (3, 0.5)
    let items = half.eatenItems
    #expect(items.map(\.grams) == [300])
    #expect(items.map(\.gramsHigh) == [300])
    #expect(items[0].id != half.items[0].id)
    #expect(MealAnalysis(title: "Dinner", items: items, confidence: 1).total == half.total)
}
