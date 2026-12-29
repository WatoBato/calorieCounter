import Foundation
import Testing
@testable import CalorieCore

private struct FixedModel: ModelClient {
    var json: String
    func answer(_ request: ModelRequest) async throws -> ModelReply { ModelReply(json: Data(json.utf8)) }
}

private let photo = MealPhoto(data: Data([1]), mediaType: .jpeg)

@Test func servingFiguresAreTurnedIntoPer100() async throws {
    let json = #"{"reading":{"basis":"serving","servingAmount":30,"servingText":"5 crackers (30 g)","kcal":140,"protein":4,"carbs":18,"fat":6,"saturatedFat":1,"sugar":2,"fiber":3,"sodiumMg":210,"unsure":["sodiumMg"]}}"#
    let reading = try #require(try await LabelReader(client: FixedModel(json: json)).read(photo))
    let per100 = try #require(reading.per100)
    #expect(abs(per100.kcal - 466.67) < 0.01)  // 140 / 30 x 100
    #expect(abs((per100.sodium ?? 0) - 700) < 0.01)
    #expect(reading.unsure == ["sodiumMg"])
}

@Test func missingFiguresGiveNoTotals() async throws {
    let noServing = #"{"reading":{"basis":"serving","servingAmount":null,"servingText":null,"kcal":140,"protein":4,"carbs":18,"fat":6,"saturatedFat":null,"sugar":null,"fiber":null,"sodiumMg":null,"unsure":[]}}"#
    #expect(try await LabelReader(client: FixedModel(json: noServing)).read(photo)?.per100 == nil)
    #expect(try await LabelReader(client: FixedModel(json: #"{"reading":null}"#)).read(photo) == nil)
}

@Test func labelSchemaIsValidJson() throws {
    #expect(try JSONSerialization.jsonObject(with: Data(LabelReader.schema.utf8)) is [String: Any])
}
