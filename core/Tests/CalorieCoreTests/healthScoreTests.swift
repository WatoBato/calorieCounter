import Testing
@testable import CalorieCore

private func amount(_ id: Int, _ grams: Double) throws -> Nutrients {
    try #require(FoodDatabase.bundled.food(id: id)).per100.scaled(by: grams / 100)
}

private func meal(_ id: Int, _ grams: Double, plants: Double? = nil, kind: HealthScore.Kind = .food) throws -> HealthScore? {
    HealthScore.meal(try amount(id, grams), grams: grams, plantShare: plants, kind: kind)
}

private func item(_ id: Int, _ grams: Double) throws -> MealItem {
    let food = try #require(FoodDatabase.bundled.food(id: id))
    return MealItem(
        name: food.name, grams: grams, gramsLow: grams, gramsHigh: grams, per100: food.per100, source: .usda(id: id, name: food.name))
}

private func day(_ foods: [(Int, Double)], plants: Double? = nil, minimum: Int = 1200) throws -> HealthScore? {
    HealthScore.day(try foods.map(amount), minimumKcal: minimum, plantShare: plants)
}

// USDA FoodData Central ids.
private let apple = 171688, frozenPancakes = 172771, mapleSyrup = 169661, fries = 170721, chickenSalad = 173312
private let lentils = 172421, cola = 174852, coffee = 171890, tapWater = 173647, dietCola = 175099, beer = 168746
private let almonds = 170158, oliveOil = 171413, salmon = 175168, wholeMilk = 171265, orangeJuice = 169098, doughnut = 174990
private let brownRice = 169704, broccoli = 169967, celery = 169988, iceberg = 169248, slider = 2706887, twizzlers = 167563

private let wholeFoods = [(brownRice, 400.0), (lentils, 300), (salmon, 200), (broccoli, 300), (apple, 364), (almonds, 30)]
private let snacks = [(frozenPancakes, 120.0), (mapleSyrup, 40), (fries, 234), (cola, 736), (doughnut, 80)]

/// Three pancakes and two tablespoons of syrup.
private func pancakesWithSyrup(plants: Double?) throws -> HealthScore? {
    HealthScore.meal(try amount(frozenPancakes, 120) + amount(mapleSyrup, 40), grams: 160, plantShare: plants)
}

// Points in the comments are worked out by hand from the Nutri-Score tables, bad minus good.

@Test func appleBeatsPancakesWithSyrup() throws {
    // Apple: 3 for sugar, less 5 for fruit = -2, so 10 * 22 / 25 = 8.8.
    let fruit = try #require(try meal(apple, 182, plants: 1))
    #expect(fruit.value == 9)
    #expect(fruit.reasons == [.goodFiber, .manyPlants])
    // Pancakes: 2 energy + 6 sugar + 4 salt = 12, so 3.2.
    let stack = try #require(try pancakesWithSyrup(plants: 0))
    #expect(stack.value == 3)
    #expect(stack.reasons == [.highSugar, .highSodium, .lowFiber, .fewPlants])
    // Still true when nobody says how much of the food is plants: 3 points against 12.
    #expect(try meal(apple, 182)?.value == 7)
    #expect(try pancakesWithSyrup(plants: nil)?.value == 3)
}

@Test func chickenSaladBeatsFries() throws {
    // Salad: 1 energy + 1 saturated fat + 2 salt - 4 protein - 2 plants = -2.
    let salad = try #require(try meal(chickenSalad, 305, plants: 0.7))
    #expect(salad.value == 9)
    #expect(salad.reasons.contains(.goodProtein))
    // Fries: 4 energy + 2 saturated fat + 2 salt - 1 protein - 1 fiber = 6, so 5.6.
    let side = try #require(try meal(fries, 117, plants: 0))
    #expect(side.value == 6)
    #expect(side.reasons == [.highEnergy, .fewPlants])
}

@Test func lentilsBeatSoda() throws {
    // Lentils: 1 energy - 3 protein - 5 fiber - 5 plants = -12, past the top of the scale.
    #expect(try meal(lentils, 198, plants: 1)?.value == 10)
    // Cola: 3 energy + 8 sugar = 11, the bottom of the drink scale.
    let soda = try #require(try meal(cola, 368, kind: .drink))
    #expect(soda.value == 0)
    #expect(soda.reasons == [.highSugar])
}

@Test func otherDrinks() throws {
    // Milk: 5 energy + 4 sugar + 1 saturated fat - 7 protein = 3, so 10 * 8 / 13 = 6.2.
    #expect(try meal(wholeMilk, 244, kind: .drink)?.value == 6)
    // Juice: 3 energy + 7 sugar - 6 fruit = 4, so 5.4.
    #expect(try meal(orangeJuice, 248, plants: 1, kind: .drink)?.value == 5)
}

@Test func waterCoffeeAndAlcoholGetNoScore() throws {
    #expect(try meal(tapWater, 500, kind: .drink) == nil)
    #expect(try meal(coffee, 590, kind: .drink) == nil)
    #expect(try meal(dietCola, 355, kind: .drink) == nil)
    #expect(try meal(beer, 355, kind: .drink) == nil)
    #expect(HealthScore.meal(.zero, grams: 0) == nil)
}

@Test func lightVegetablesAreNotWater() throws {
    // Nothing bad, less 5 for vegetables: -5, the top of the scale.
    #expect(try meal(celery, 100, plants: 1)?.value == 10)
    #expect(try meal(iceberg, 100, plants: 1)?.value == 10)
    #expect(try meal(tapWater, 500) == nil)
    #expect(try meal(coffee, 240) == nil)
}

@Test(arguments: [(slider, 150.0, 2), (doughnut, 80, 0)])
func aDrinkOnTheSideNeverLiftsTheScore(food: Int, grams: Double, value: Int) throws {
    let alone = try #require(HealthScore.meal([try item(food, grams)], plantShare: 0))
    #expect(alone.value == value)
    #expect(HealthScore.meal([try item(food, grams), try item(tapWater, 500)], plantShare: 0) == alone)
    for drink in [cola, orangeJuice, beer] {
        let both = try #require(HealthScore.meal([try item(food, grams), try item(drink, 500)], plantShare: 0))
        #expect(both.value <= value)
        #expect(Set(both.reasons).isSuperset(of: alone.reasons.filter { [.highSugar, .highSaturatedFat, .highSodium].contains($0) }))
    }
}

@Test func drinksAloneKeepTheirWeight() throws {
    let soda = [try item(cola, 368)]
    #expect(HealthScore.meal(soda, kind: .drink) == (try meal(cola, 368, kind: .drink)))
    #expect(HealthScore.meal(soda) == (try meal(cola, 368)))
    // Milk could be soup or yogurt, so its weight counts.
    #expect(HealthScore.meal([try item(wholeMilk, 200), try item(doughnut, 40)]) == HealthScore.meal(
        try amount(wholeMilk, 200) + amount(doughnut, 40), grams: 240))
}

@Test func nutsAndOilsHaveTheirOwnTable() throws {
    // Almonds: 1 energy from saturated fat + 1 sugar - 7 protein - 5 fiber = -10.
    #expect(try meal(almonds, 30, kind: .nutsOrOil)?.value == 10)
    // Olive oil: 4 energy from saturated fat + 1 fat ratio - 5 for olives = 0.
    #expect(try meal(oliveOil, 13.5, plants: 1, kind: .nutsOrOil)?.value == 8)
}

@Test func plainFoodsLandWhereTheyShould() throws {
    // Salmon: 2 energy + 2 saturated fat - 7 protein = -3, so 9.2.
    #expect(try meal(salmon, 150, plants: 0)?.value == 9)
    // Doughnut: 5 energy + 5 sugar + 10 saturated fat + 5 salt = 25. Protein stops counting at 11.
    let treat = try #require(try meal(doughnut, 40, plants: 0))
    #expect(treat.value == 0)
    #expect(treat.reasons == [.highSugar, .highSaturatedFat, .highSodium, .highEnergy, .lowFiber, .fewPlants])
}

@Test func unknownValuesAreNotTakenAsZero() {
    let noSodium = Nutrients(kcal: 200, protein: 5, carbs: 30, fat: 6, fiber: 2, sugar: 10, saturatedFat: 2)
    #expect(HealthScore.meal(noSodium, grams: 100) == nil)
    let noSaturatedFat = Nutrients(kcal: 200, protein: 5, carbs: 30, fat: 6, fiber: 2, sugar: 10, sodium: 100)
    #expect(HealthScore.meal(noSaturatedFat, grams: 100) == nil)
    // Too little fat for the missing number to matter.
    let fuji = Nutrients(kcal: 63, protein: 0.2, carbs: 15.2, fat: 0.18, fiber: 2.1, sugar: 11.7, sodium: 1)
    #expect(HealthScore.meal(fuji, grams: 100, plantShare: 1)?.value == 9)
}

@Test func unknownSugarStaysUnknownInAMixedMeal() throws {
    let sweets = try item(twizzlers, 100)
    #expect(sweets.per100.sugar == nil && sweets.per100.carbs > 70)
    for other in [tapWater, wholeMilk, apple] {
        #expect(HealthScore.meal([sweets, try item(other, 244)], plantShare: 0) == nil)
        #expect(HealthScore.meal(sweets.nutrients + (try amount(other, 244)), grams: 344, plantShare: 0) == nil)
    }
    #expect(try day(wholeFoods + [(twizzlers, 100)], plants: 0.85) == nil)
    // A gram or two of it can't move a day's score.
    #expect(try day(wholeFoods + [(twizzlers, 2)], plants: 0.85) == day(wholeFoods, plants: 0.85))
}

@Test func dayMeetsOrMissesTheIndexLimits() {
    // At the index's best limits for 2,000 kcal: 6.5% sugar, 8% saturated fat, 2,200 mg sodium.
    let best = Nutrients(kcal: 2000, protein: 50, carbs: 250, fat: 70, fiber: 28, sugar: 32, saturatedFat: 17.7, sodium: 2200)
    #expect(HealthScore.day([best], minimumKcal: 1200)?.value == 100)
    #expect(HealthScore.day([best], minimumKcal: 1200, plantShare: 0.5)?.value == 100)
    #expect(HealthScore.day([best], minimumKcal: 1200, plantShare: 0.5)?.reasons == [.goodFiber, .goodProtein, .manyPlants])

    // At its worst limits: 26% sugar, 16% saturated fat, 4,000 mg sodium.
    let worst = Nutrients(kcal: 2000, protein: 0, carbs: 250, fat: 100, fiber: 0, sugar: 130, saturatedFat: 35.6, sodium: 4000)
    #expect(HealthScore.day([worst], minimumKcal: 1200, plantShare: 0)?.value == 0)
    #expect(HealthScore.day([worst], minimumKcal: 1200, plantShare: 0)?.reasons == [.highSugar, .highSaturatedFat, .highSodium, .lowFiber, .lowProtein, .fewPlants])
}

@Test func dayBetweenTheLimits() {
    // Sugar 16.25%, saturated fat 12%, sodium 1.55 g and fiber 7 g per 1,000 kcal: half marks each. Protein: full marks.
    let middle = Nutrients(kcal: 2000, protein: 75, carbs: 250, fat: 78, fiber: 14, sugar: 81.25, saturatedFat: 80.0 / 3, sodium: 3100)
    #expect(HealthScore.day([middle], minimumKcal: 1200)?.value == 60)
    // A quarter plants: sugar falls to 12.19% (7.08 of 10) and plants earn 15 of 30, so 47.08 of 80.
    #expect(HealthScore.day([middle], minimumKcal: 1200, plantShare: 0.25)?.value == 59)
}

@Test func eatingVeryLittleEarnsNoDayScore() throws {
    #expect(try day([(apple, 600)], plants: 1) == nil)
    #expect(HealthScore.day([Nutrients(kcal: 1500, protein: 80, carbs: 150, fat: 50)], minimumKcal: 1200) == nil)
    // 2.3 kg of broccoli is 805 kcal.
    #expect(try day([(broccoli, 2300)], plants: 1) == nil)
    let kcal = try wholeFoods.map(amount).reduce(.zero, +).kcal
    let most = Int(kcal)
    #expect(try day(wholeFoods, plants: 0.85, minimum: most) != nil)
    #expect(try day(wholeFoods, plants: 0.85, minimum: most + 1) == nil)
}

@Test func wholeFoodDayBeatsSnackDay() throws {
    let good = try #require(try day(wholeFoods, plants: 0.85))
    let poor = try #require(try day(snacks, plants: 0))
    #expect(good.value > 85)
    #expect(poor.value < 45)
    #expect(poor.reasons.contains(.highSugar))
}

@Test func plantsDoNotHideTheSugarInSoda() throws {
    #expect(try day(wholeFoods, plants: 0.85)?.value == 100)
    // 2 kg of cola has 199 g of sugar, over 30% of the day's energy: no marks out of 10 for sugar, so 70 of 80.
    let withCola = try #require(try day(wholeFoods + [(cola, 2000)], plants: 0.85))
    #expect(withCola.value == 88)
    #expect(withCola.reasons.contains(.highSugar))
}

@Test(arguments: [nil, 0.0])
func beerNeitherEarnsNorLiftsADayScore(plants: Double?) throws {
    #expect(try day([(beer, 4260)], plants: plants) == nil)
    #expect(try day(snacks + [(beer, 2130)], plants: plants) == day(snacks, plants: plants))
}
