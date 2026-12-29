import Foundation
import Testing
@testable import CalorieCore

private let noon = Date(timeIntervalSince1970: 1_800_000_000)
private func after(_ minutes: Double) -> Date { noon.addingTimeInterval(60 * minutes) }

@Test func aLimitHoldsEveryMealUntilItResets() throws {
    var queue = MealQueue()
    let ramen = queue.add(MealRequest(note: "ramen"), at: noon)
    let salad = queue.add(MealRequest(note: "salad"), at: after(1))
    #expect(queue.next(at: after(1)) == ramen)
    queue.fail(ramen.id, with: ModelError.rateLimited(retryAfter: 3600), at: noon)
    #expect(queue.isAtLimit)
    #expect(queue.pausedUntil == after(60))
    #expect(queue.next(at: after(59)) == nil)
    #expect(queue.next(at: after(60))?.id == ramen.id)
    queue.remove(ramen.id, wasCounted: true)
    #expect(queue.pausedUntil == nil && !queue.isAtLimit)
    #expect(queue.next(at: after(60))?.id == salad.id)
    #expect(salad.loggedAt == after(1))
}

@Test func withoutAResetTimeItWaitsLongerEachTime() {
    var queue = MealQueue()
    let meal = queue.add(MealRequest(note: "ramen"), at: noon)
    for minutes in [5.0, 15, 30, 60, 60] {
        queue.fail(meal.id, with: ModelError.rateLimited(retryAfter: nil), at: noon)
        #expect(queue.pausedUntil == after(minutes))
    }
    #expect(queue.meals[0].problem == nil)  // a limit never gives up
}

@Test func waitingCanBeTurnedOff() {
    var queue = MealQueue()
    let meal = queue.add(MealRequest(note: "ramen"), at: noon)
    queue.fail(meal.id, with: ModelError.rateLimited(retryAfter: 60), at: noon, waitsForReset: false)
    #expect(queue.meals[0].problem != nil)
    #expect(queue.next(at: after(90)) == nil)
    queue.retryAll()
    #expect(queue.next(at: noon)?.id == meal.id)
}

@Test func aProblemForTheUserDoesNotBlockTheOthers() {
    var queue = MealQueue()
    let first = queue.add(MealRequest(note: "a"), at: noon)
    let second = queue.add(MealRequest(note: "b"), at: noon)
    queue.fail(first.id, with: ModelError.refused, at: noon)
    #expect(queue.next(at: noon)?.id == second.id)
    queue.fail(second.id, with: ModelError.server(status: 429, message: "Spend limit reached. Access resumes 1 June."), at: noon)
    #expect(queue.meals[1].problem == "Spend limit reached. Access resumes 1 June.")
}

@Test func lostConnectionsAreRetriedThenHandedOver() {
    var queue = MealQueue()
    let meal = queue.add(MealRequest(note: "ramen"), at: noon)
    queue.fail(meal.id, with: ModelError.network("lost"), at: noon)
    #expect(queue.pausedUntil == noon.addingTimeInterval(30))  // 15 x 2
    #expect(!queue.isAtLimit)
    for _ in 0..<4 { queue.fail(meal.id, with: ModelError.network("lost"), at: noon) }
    #expect(queue.meals[0].problem != nil)
}

@Test func theQueueSurvivesARestart() throws {
    var queue = MealQueue()
    let photo = MealPhoto(data: Data([1, 2, 3]), mediaType: .jpeg)
    let meal = queue.add(MealRequest(photos: [photo], note: "ramen", vessel: .ramenBowl, knownGrams: 540), at: noon)
    queue.fail(meal.id, with: ModelError.rateLimited(retryAfter: 600), at: noon)
    let restored = try JSONDecoder().decode(MealQueue.self, from: JSONEncoder().encode(queue))
    #expect(restored == queue)
    #expect(restored.next(at: after(10))?.request.photos == [photo])
}
