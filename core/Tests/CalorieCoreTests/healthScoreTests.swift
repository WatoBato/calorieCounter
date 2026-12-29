import Testing
@testable import CalorieCore

private func amount(_ id: Int, _ grams: Double) throws -> Nutrients {
    try #require(FoodDatabase.bundled.food(id: id)).per100.scaled(by: grams / 100)
}

private func meal(_ id: Int, _ grams: Double, plants: Double? = nil, kind: HealthScore.Kind = .food) throws -> HealthScore? {
    HealthScore.meal(try amount(id, grams), grams: grams, plantShare: plants, kind: kind)
}

// USDA FoodData Central ids.
private let apple = 171688, frozenPancakes = 172771, mapleSyrup = 169661, fries = 170721, chickenSalad = 173312
private let lentils = 172421, cola = 174852, coffee = 171890, tapWater = 173647, dietCola = 175099, beer = 168746
private let almonds = 170158, oliveOil = 171413, salmon = 175168, wholeMilk = 171265, orangeJuice = 169098, doughnut = 174990
private let brownRice = 169704, broccoli = 169967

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

@Test func dayMeetsOrMissesTheIndexLimits() {
    // At the index's best limits for 2,000 kcal: 6.5% sugar, 8% saturated fat, 2,200 mg sodium.
    let best = Nutrients(kcal: 2000, protein: 50, carbs: 250, fat: 70, fiber: 28, sugar: 32, saturatedFat: 17.7, sodium: 2200)
    #expect(HealthScore.day(best)?.value == 100)
    #expect(HealthScore.day(best, plantShare: 0.5)?.value == 100)
    #expect(HealthScore.day(best, plantShare: 0.5)?.reasons == [.goodFiber, .goodProtein, .manyPlants])

    // At its worst limits: 26% sugar, 16% saturated fat, 4,000 mg sodium.
    let worst = Nutrients(kcal: 2000, protein: 0, carbs: 250, fat: 100, fiber: 0, sugar: 130, saturatedFat: 35.6, sodium: 4000)
    #expect(HealthScore.day(worst, plantShare: 0)?.value == 0)
    #expect(HealthScore.day(worst, plantShare: 0)?.reasons == [.highSugar, .highSaturatedFat, .highSodium, .lowFiber, .lowProtein, .fewPlants])
}

@Test func dayBetweenTheLimits() {
    // Sugar 16.25%, saturated fat 12%, sodium 1.55 g and fiber 7 g per 1,000 kcal: half marks each. Protein: full marks.
    let middle = Nutrients(kcal: 2000, protein: 75, carbs: 250, fat: 78, fiber: 14, sugar: 81.25, saturatedFat: 80.0 / 3, sodium: 3100)
    #expect(HealthScore.day(middle)?.value == 60)
    // A quarter plants: sugar falls to 12.19% (7.08 of 10) and plants earn 15 of 30, so 47.08 of 80.
    #expect(HealthScore.day(middle, plantShare: 0.25)?.value == 59)
}

@Test func eatingVeryLittleEarnsNoDayScore() throws {
    #expect(HealthScore.day(try amount(apple, 600), plantShare: 1) == nil)
    #expect(HealthScore.day(Nutrients(kcal: 1500, protein: 80, carbs: 150, fat: 50)) == nil)
}

@Test func wholeFoodDayBeatsSnackDay() throws {
    let whole = try [(brownRice, 400.0), (lentils, 300), (salmon, 200), (broccoli, 300), (apple, 364), (almonds, 30)]
        .map(amount).reduce(.zero, +)
    let snacks = try [(frozenPancakes, 120.0), (mapleSyrup, 40), (fries, 234), (cola, 736), (doughnut, 80)].map(amount).reduce(.zero, +)
    let good = try #require(HealthScore.day(whole, plantShare: 0.85))
    let poor = try #require(HealthScore.day(snacks, plantShare: 0))
    #expect(good.value > 85)
    #expect(poor.value < 45)
    #expect(poor.reasons.contains(.highSugar))
}
