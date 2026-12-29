import Foundation
import Testing
@testable import CalorieCore

/// Answers each step from a script and keeps what it was asked.
private actor ScriptedModel: ModelClient {
    enum Step { case findPlace, research, measure, estimate, pickRow }
    private let answers: [Step: String]
    private(set) var asked: [(step: Step, request: ModelRequest)] = []

    init(_ answers: [Step: String]) { self.answers = answers }

    func answer(_ request: ModelRequest) async throws -> ModelReply {
        let step: Step = switch request.system {
        case Prompts.findPlace: .findPlace
        case Prompts.research: .research
        case Prompts.measure: .measure
        case Prompts.pickRow: .pickRow
        default: .estimate
        }
        asked.append((step, request))
        guard let answer = answers[step] else { throw ModelError.badAnswer("no script for \(step)") }
        return ModelReply(json: Data(answer.utf8))
    }

    func steps() -> [Step] { asked.map(\.step) }
    func text(of step: Step) -> String { asked.first { $0.step == step }?.request.userText ?? "" }
}

private let photo = MealPhoto(data: Data([1, 2, 3]), mediaType: .jpeg)

private func item(
    _ name: String, grams: Double, kcal: Double, protein: Double = 0, carbs: Double = 0, fat: Double = 0, query: String = "zzqqxx",
    publishedKcal: String = "null", url: String = "null"
) -> String {
    """
    {"name":"\(name)","reason":"r","grams":\(grams),"gramsLow":\(grams * 0.8),"gramsHigh":\(grams * 1.25),"isHidden":false,"usdaQuery":"\(query)",
    "per100":{"kcal":\(kcal),"protein":\(protein),"carbs":\(carbs),"fat":\(fat),"fiber":0,"sugar":0,"saturatedFat":0,"sodium":0},
    "publishedKcal":\(publishedKcal),"publishedProtein":null,"publishedCarbs":null,"publishedFat":null,"publishedUrl":\(url)}
    """
}

private func meal(_ items: String...) -> String {
    """
    {"scale":"s","title":"Lunch","kind":"food","items":[\(items.joined(separator: ","))],"plantShare":0.5,"confidence":0.7,"question":null}
    """
}

@Test func sumsAreDoneInCodeFromTheMatchedRow() async throws {
    let rice = try #require(FoodDatabase.bundled.search("rice white long-grain cooked").first { (110...140).contains($0.per100.kcal) })
    let model = ScriptedModel([
        .estimate: meal(item("Rice", grams: 200, kcal: 130, protein: 2.7, carbs: 28, fat: 0.3, query: rice.name)),
        .pickRow: #"{"choices":[{"food":0,"id":\#(rice.id)}]}"#,
    ])
    let analysis = try await MealAnalyzer(client: model, measuresFirst: false).analyze(MealRequest(photos: [photo]))
    #expect(analysis.items[0].source == .usda(id: rice.id, name: rice.name))
    #expect(abs(analysis.total.kcal - rice.per100.kcal * 2) < 0.001)
}

@Test func aRowFarFromTheFoodIsDropped() async throws {
    // Dry rice has about 365 kcal per 100 g, cooked about 130: picking dry for cooked would nearly triple the answer.
    let dry = try #require(FoodDatabase.bundled.search("rice white long-grain raw", limit: 12).first { $0.per100.kcal > 340 })
    let model = ScriptedModel([
        .estimate: meal(item("Rice", grams: 100, kcal: 130, protein: 2.7, carbs: 28, fat: 0.3, query: dry.name)),
        .pickRow: #"{"choices":[{"food":0,"id":\#(dry.id)}]}"#,
    ])
    let analysis = try await MealAnalyzer(client: model, measuresFirst: false).analyze(MealRequest(photos: [photo]))
    #expect(analysis.items[0].source == .modelEstimate)
    #expect(analysis.total.kcal == 130)
}

@Test func scaleWeightIsMetExactlyAndSharesAreKept() async throws {
    let model = ScriptedModel([.estimate: meal(item("A", grams: 100, kcal: 100), item("B", grams: 300, kcal: 200))])
    let analysis = try await MealAnalyzer(client: model, matchesFoodTable: false, measuresFirst: false)
        .analyze(MealRequest(photos: [photo], knownGrams: 200))
    #expect(analysis.items.map(\.grams) == [50, 150])
    #expect(analysis.total.kcal == 350)  // 50 g x 1 + 150 g x 2
}

@Test func measuredVolumesReachTheEstimate() async throws {
    let model = ScriptedModel([
        .measure: """
            {"scaleClues":[],"vesselWidthCm":20,"view":"above","foods":[{"name":"Tofu","lengthCm":10,"widthCm":5,"heightCm":2,"fillShare":0.8}]}
            """,
        .estimate: meal(item("Tofu", grams: 80, kcal: 100)),
    ])
    _ = try await MealAnalyzer(client: model, matchesFoodTable: false, measuresFirst: true).analyze(MealRequest(photos: [photo]))
    let text = await model.text(of: .estimate)
    #expect(text.contains("about 80 ml of food"))  // 10 x 5 x 2 x 0.8
    #expect(text.contains("20.0 cm wide"))
}

@Test func aPlaceInTheNoteStartsTheLookup() async throws {
    let model = ScriptedModel([
        .findPlace: #"{"place":"Corner Deli, Oakland"}"#,
        .research: #"{"isConfirmed":true,"summary":"s","facts":[{"text":"Soup is 300 kcal a bowl","url":"https://deli.example.com/menu"},{"text":"bad","url":"javascript:x"}]}"#,
        .estimate: meal(item("Soup", grams: 400, kcal: 60, publishedKcal: "300", url: #""https://deli.example.com/menu""#)),
    ])
    let analysis = try await MealAnalyzer(client: model, matchesFoodTable: false, measuresFirst: false).analyze(MealRequest(note: "soup from Corner Deli"))
    #expect(await model.text(of: .research).contains("Corner Deli, Oakland"))
    #expect(analysis.research?.facts.count == 1)
    #expect(analysis.items[0].source == .published(url: "https://deli.example.com/menu"))
    #expect(abs(analysis.total.kcal - 300) < 0.001)
}

@Test func publishedFiguresNeedAPageThatWasRead() async throws {
    let model = ScriptedModel([.estimate: meal(item("Soup", grams: 400, kcal: 60, publishedKcal: "300", url: #""https://made.example.com/up""#))])
    let analysis = try await MealAnalyzer(client: model, matchesFoodTable: false, measuresFirst: false).analyze(MealRequest(photos: [photo]))
    #expect(analysis.items[0].source == .modelEstimate)
}

@Test func noPlaceAndLookupsOffMeanNoSearch() async throws {
    let homeMade = ScriptedModel([.findPlace: #"{"place":null}"#, .estimate: meal(item("Soup", grams: 400, kcal: 60))])
    let first = try await MealAnalyzer(client: homeMade, matchesFoodTable: false, measuresFirst: false).analyze(MealRequest(note: "home made soup"))
    #expect(first.research == nil)
    let off = ScriptedModel([.estimate: meal(item("Soup", grams: 400, kcal: 60))])
    _ = try await MealAnalyzer(client: off, matchesFoodTable: false, measuresFirst: false, looksUpPlaces: false)
        .analyze(MealRequest(note: "soup", place: "Corner Deli"))
    #expect(await off.steps() == [.estimate])
}

@Test func correctionCarriesTheEarlierAnswerAndKeepsServings() async throws {
    let model = ScriptedModel([.estimate: meal(item("Brown rice", grams: 60, kcal: 112))])
    var earlier = MealAnalysis(
        title: "Rice bowl",
        items: [MealItem(name: "White rice", grams: 120, gramsLow: 100, gramsHigh: 140, per100: Nutrients(kcal: 130, protein: 3, carbs: 28, fat: 0), source: .modelEstimate)],
        confidence: 0.6)
    earlier.servings = 2
    let refined = try await MealAnalyzer(client: model, matchesFoodTable: false, measuresFirst: false)
        .refine(earlier, request: MealRequest(photos: [photo]), correction: "It was brown rice and I left half")
    let text = await model.text(of: .estimate)
    #expect(text.contains("White rice: 120 g") && text.contains("It was brown rice and I left half"))
    #expect(refined.servings == 2)
}

@Test func rangeHoldsTheEstimateAndGrowsWithDoubt() {
    func analysis(low: Double, high: Double) -> MealAnalysis {
        MealAnalysis(title: "", items: [MealItem(
            name: "", grams: 100, gramsLow: low, gramsHigh: high, per100: Nutrients(kcal: 200, protein: 0, carbs: 50, fat: 0), source: .modelEstimate)],
            confidence: 1)
    }
    // 20 g under and 30 g over at 2 kcal/g, widened 1.8 times: 200 - 72 and 200 + 108.
    #expect(abs(analysis(low: 80, high: 130).kcalRange.lowerBound - 128) < 0.001)
    #expect(abs(analysis(low: 80, high: 130).kcalRange.upperBound - 308) < 0.001)
    #expect(analysis(low: 100, high: 100).kcalRange == 200...200)
}

@Test func shareEatenScalesTheTotal() async throws {
    let model = ScriptedModel([.estimate: meal(item("Pizza", grams: 200, kcal: 250))])
    let analysis = try await MealAnalyzer(client: model, matchesFoodTable: false, measuresFirst: false)
        .analyze(MealRequest(photos: [photo], shareEaten: 0.5))
    #expect(analysis.total.kcal == 250)
    #expect(analysis.totalGrams == 100)
}
