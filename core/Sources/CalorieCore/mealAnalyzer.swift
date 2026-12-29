import Foundation

/// Turns photos and notes into a meal with sourced nutrition.
///
/// 1. When the user names a place or brand, in its own field or in the note, look it up on the web.
/// 2. Measure the food: real sizes first, volume worked out in code.
/// 3. Ask the model what the foods are and how much there is of each.
/// 4. Match each food to a USDA row. The model picks from a short list; code drops a pick whose
///    figures are far off. Where nothing fits, the model's own figures stand in.
/// Code does all the sums.
public struct MealAnalyzer: Sendable {
    public var client: any ModelClient
    public var database: FoodDatabase
    public var effort: ModelRequest.Effort
    /// Uses USDA figures where a row fits. Off, the model's own figures stand.
    public var matchesFoodTable: Bool
    /// Works out real sizes in a step of its own before judging weight.
    public var measuresFirst: Bool
    /// Off keeps the app from searching the web.
    public var looksUpPlaces: Bool

    public init(
        client: any ModelClient, database: FoodDatabase = .bundled, effort: ModelRequest.Effort = .medium,
        matchesFoodTable: Bool = true, measuresFirst: Bool = true, looksUpPlaces: Bool = true
    ) {
        self.client = client
        self.database = database
        self.effort = effort
        self.matchesFoodTable = matchesFoodTable
        self.measuresFirst = measuresFirst
        self.looksUpPlaces = looksUpPlaces
    }

    public func analyze(_ request: MealRequest) async throws -> MealAnalysis {
        async let research = research(request)
        async let sizes = measuresFirst && !request.photos.isEmpty ? measure(request) : nil
        return try await estimate(request, research: research, sizes: sizes, extraText: "")
    }

    /// Applies the user's correction ("it was turkey, not beef", "half the rice") to an earlier answer.
    public func refine(_ analysis: MealAnalysis, request: MealRequest, correction: String) async throws -> MealAnalysis {
        let earlier = analysis.items.map { item in
            "- \(item.name): \(Int(item.grams.rounded())) g, \(Int(item.per100.kcal.rounded())) kcal per 100 g"
        }.joined(separator: "\n")
        let extraText = "\(Prompts.refineNote)\nEarlier answer, \(analysis.title):\n\(earlier)\nThe user says: \(correction)"
        var refined = try await estimate(request, research: analysis.research, sizes: analysis.sizes, extraText: extraText)
        refined.servings = analysis.servings
        return refined
    }

    /// Looks the place up. Returns nil when the user named none, or when look-ups are off.
    public func research(_ request: MealRequest) async throws -> Research? {
        guard looksUpPlaces, let place = try await place(in: request) else { return nil }
        var named = request
        named.place = place
        let reply = try await client.answer(ModelRequest(
            system: Prompts.research, userText: named.contextText, photos: request.photos,
            schemaJson: Prompts.researchSchema, allowsWeb: true, effort: effort))
        do {
            var found = try JSONDecoder().decode(Research.self, from: reply.json)
            found.facts.removeAll { URL(string: $0.url)?.scheme?.hasPrefix("http") != true }
            return found
        } catch { throw ModelError.badAnswer("research: \(error)") }
    }

    private func place(in request: MealRequest) async throws -> String? {
        let typed = request.place.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        guard !request.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let reply = try await client.answer(ModelRequest(
            system: Prompts.findPlace, userText: "Note: \(request.note)", schemaJson: Prompts.findPlaceSchema, effort: .low))
        struct PlaceAnswer: Decodable { var place: String? }
        let found = try? JSONDecoder().decode(PlaceAnswer.self, from: reply.json).place?.trimmingCharacters(in: .whitespacesAndNewlines)
        return found?.isEmpty == false ? found : nil
    }

    private func measure(_ request: MealRequest) async throws -> MeasuredScene? {
        let reply = try await client.answer(ModelRequest(
            system: Prompts.measure, userText: request.contextText, photos: request.photos, schemaJson: Prompts.measureSchema, effort: effort))
        guard let scene = try? JSONDecoder().decode(MeasuredScene.self, from: reply.json), !scene.foods.isEmpty else { return nil }
        return scene
    }

    private func text(for scene: MeasuredScene) -> String {
        func short(_ value: Double) -> String { String(format: "%.1f", value) }
        let foods = scene.foods.map { food in
            "- \(food.name): \(short(food.lengthCm)) x \(short(food.widthCm)) cm, \(short(food.heightCm)) cm high, about \(Int(food.volumeMl.rounded())) ml of food"
        }.joined(separator: "\n")
        let vessel = scene.vesselWidthCm.map { "The vessel is about \(short($0)) cm wide. " } ?? ""
        return "Sizes measured from the photo in an earlier step (take these as the scale; correct one only if the photo plainly shows it is wrong). \(vessel)\n\(foods)"
    }

    private func estimate(_ request: MealRequest, research: Research?, sizes: MeasuredScene?, extraText: String) async throws -> MealAnalysis {
        var text = request.contextText
        if let research {
            text += "\n\nResearch on the place\(research.isConfirmed ? "" : " (not confirmed)"): \(research.summary)\n"
            text += research.facts.map { "- \($0.text) [\($0.url)]" }.joined(separator: "\n")
        }
        if let sizes { text += "\n\n\(self.text(for: sizes))" }
        if !extraText.isEmpty { text += "\n\n\(extraText)" }
        let reply = try await client.answer(ModelRequest(
            system: Prompts.estimate, userText: text, photos: request.photos, schemaJson: Prompts.estimateSchema, effort: effort))
        let answer: EstimateAnswer
        do { answer = try JSONDecoder().decode(EstimateAnswer.self, from: reply.json) } catch {
            throw ModelError.badAnswer("estimate: \(error)")
        }
        let answerItems = answer.items.filter { $0.grams > 0 }
        let rows = matchesFoodTable ? try await pickRows(answerItems) : answerItems.map { _ in nil }
        var items = zip(answerItems, rows).map { item(from: $0, row: $1, research: research) }
        if let knownGrams = request.knownGrams, knownGrams > 0 { items = MealAnalyzer.fit(items, toGrams: knownGrams) }
        return MealAnalysis(
            title: answer.title, items: items, shareEaten: min(1, max(0, request.shareEaten)),
            confidence: min(1, max(0, answer.confidence)), question: answer.question, research: research, sizes: sizes,
            kind: HealthScore.Kind(rawValue: answer.kind) ?? .food, plantShare: min(1, max(0, answer.plantShare)))
    }

    /// Scales item weights so that they add up to the weight from the user's scale.
    static func fit(_ items: [MealItem], toGrams knownGrams: Double) -> [MealItem] {
        let sum = items.reduce(0) { $0 + $1.grams }
        guard sum > 0 else { return items }
        let factor = knownGrams / sum
        return items.map { item in
            var fitted = item
            fitted.grams *= factor
            fitted.gramsLow = min(fitted.grams, item.gramsLow * factor)
            fitted.gramsHigh = max(fitted.grams, item.gramsHigh * factor)
            return fitted
        }
    }

    /// Finds a USDA row for each food, or nil where none fits.
    private func pickRows(_ items: [EstimateAnswer.Item]) async throws -> [Food?] {
        let candidates = items.map { database.search($0.usdaQuery, limit: 12) }
        guard candidates.contains(where: { !$0.isEmpty }) else { return items.map { _ in nil } }
        func numbers(_ n: Nutrients) -> String {
            "\(Int(n.kcal.rounded())) kcal, protein \(Int(n.protein.rounded())), carbs \(Int(n.carbs.rounded())), fat \(Int(n.fat.rounded()))"
        }
        let text = zip(items, candidates).enumerated().map { index, pair in
            let rows = pair.1.map { "  \($0.id): \($0.name) | \(numbers($0.per100))" }.joined(separator: "\n")
            return "Food \(index): \(pair.0.name) (\(pair.0.usdaQuery)), judged at \(numbers(pair.0.per100.nutrients))\n\(rows)"
        }.joined(separator: "\n\n")
        let reply = try await client.answer(ModelRequest(
            system: Prompts.pickRow, userText: text, schemaJson: Prompts.pickRowSchema, effort: .low))
        guard let answer = try? JSONDecoder().decode(RowAnswer.self, from: reply.json) else { return items.map { _ in nil } }
        return items.indices.map { index in
            guard let id = answer.choices.first(where: { $0.food == index })?.id,
                  let food = candidates[index].first(where: { $0.id == id })
            else { return nil }
            // Guards against a dry or raw row for a cooked food.
            return MealAnalyzer.distance(food.per100, items[index].per100.nutrients) <= 2 ? food : nil
        }
    }

    func item(from answer: EstimateAnswer.Item, row: Food?, research: Research?) -> MealItem {
        let grams = min(answer.grams, 5000)
        let own = answer.per100.nutrients
        var per100 = own
        var source = NutritionSource.modelEstimate
        if let published = publishedPer100(answer, grams: grams, research: research, own: own) {
            per100 = published.values
            source = published.source
        } else if let row {
            per100 = row.per100
            source = .usda(id: row.id, name: row.name)
        }
        return MealItem(
            name: answer.name, grams: grams, gramsLow: min(grams, max(0, answer.gramsLow)), gramsHigh: max(grams, answer.gramsHigh),
            per100: per100, source: source, isHidden: answer.isHidden, reason: answer.reason)
    }

    /// Takes published figures only when their url is one the research step read.
    private func publishedPer100(
        _ answer: EstimateAnswer.Item, grams: Double, research: Research?, own: Nutrients
    ) -> (values: Nutrients, source: NutritionSource)? {
        guard let kcal = answer.publishedKcal, let url = answer.publishedUrl, kcal >= 0, kcal / grams <= 9.2,
              research?.facts.contains(where: { $0.url == url }) == true
        else { return nil }
        var values = own
        let ownScale = own.kcal > 0 ? (kcal * 100 / grams) / own.kcal : 1
        values = values.scaled(by: ownScale)
        values.kcal = kcal * 100 / grams
        if let protein = answer.publishedProtein { values.protein = protein * 100 / grams }
        if let carbs = answer.publishedCarbs { values.carbs = carbs * 100 / grams }
        if let fat = answer.publishedFat { values.fat = fat * 100 / grams }
        return (values, .published(url: url))
    }

    /// 0 for the same make-up; above 1 means too far apart to be the same food.
    static func distance(_ row: Nutrients, _ own: Nutrients) -> Double {
        let energyGap = abs(row.kcal - own.kcal) / max(25, 0.3 * own.kcal)
        let macroGap = (4 * abs(row.protein - own.protein) + 4 * abs(row.carbs - own.carbs) + 9 * abs(row.fat - own.fat))
            / max(60, 0.7 * own.kcal)
        return max(energyGap, macroGap)
    }
}

struct RowAnswer: Decodable {
    struct Choice: Decodable { var food: Int; var id: Int? }
    var choices: [Choice]
}

struct EstimateAnswer: Decodable {
    struct Per100: Decodable {
        var kcal, protein, carbs, fat, fiber, sugar, saturatedFat, sodium: Double

        var nutrients: Nutrients {
            Nutrients(
                kcal: min(902, max(0, kcal)), protein: min(100, max(0, protein)), carbs: min(100, max(0, carbs)),
                fat: min(100, max(0, fat)), fiber: max(0, fiber), sugar: max(0, sugar), saturatedFat: max(0, saturatedFat), sodium: max(0, sodium))
        }
    }

    struct Item: Decodable {
        var name, reason, usdaQuery: String
        var grams, gramsLow, gramsHigh: Double
        var isHidden: Bool
        var per100: Per100
        var publishedKcal, publishedProtein, publishedCarbs, publishedFat: Double?
        var publishedUrl: String?
    }

    var scale, title, kind: String
    var items: [Item]
    var plantShare, confidence: Double
    var question: String?
}
