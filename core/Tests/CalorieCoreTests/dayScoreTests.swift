import Foundation
import Testing
@testable import CalorieCore

private let good = Nutrients(kcal: 800, protein: 40, carbs: 100, fat: 24, fiber: 14, sugar: 10, saturatedFat: 4, sodium: 700)

private func meal(_ nutrients: Nutrients, grams: Double = 100, plantShare: Double? = nil, kind: HealthScore.Kind = .food, shareEaten: Double = 1) -> LoggedMeal {
    var analysis = MealAnalysis(name: "Food", grams: grams, per100: nutrients.scaled(by: 100 / grams), source: .user, kind: kind)
    (analysis.plantShare, analysis.shareEaten) = (plantShare, shareEaten)
    return LoggedMeal(date: Date(timeIntervalSince1970: 0), calendar: Calendar(identifier: .gregorian), origin: .search, meal: analysis)
}

private func score(_ meals: LoggedMeal...) -> HealthScore? {
    var record = DayRecord()
    record.meals = meals
    return record.healthScore(minimumKcal: 1200)
}

@Test func dayScoreCountsOnlyWhatWasEaten() {
    #expect(score(meal(good), meal(good))?.value == HealthScore.day([good, good], minimumKcal: 1200)?.value)
    #expect(score(meal(good), meal(good, shareEaten: 0.25)) == nil)
    #expect(score() == nil)
}

@Test func dayScoreWeighsPlantsByGramsWithoutDrinks() {
    let day = HealthScore.day([good, good, .zero], minimumKcal: 1200, plantShare: 0.25)
    #expect(score(meal(good, grams: 300, plantShare: 0), meal(good, plantShare: 1), meal(.zero, grams: 500, kind: .drink)) == day)
}

@Test func dayScoreLeavesPlantsOutWhenAMealDoesNotSay() {
    #expect(score(meal(good, plantShare: 0), meal(good)) == HealthScore.day([good, good], minimumKcal: 1200))
}
