import Foundation

/// Turns photos and notes into a meal with sourced nutrition.
///
/// 1. When the user names a place or brand, in its own field or in the note, look it up on the web.
/// 2. Measure the food: real sizes first, volume worked out in code.
/// 3. Ask the model what the foods are and how much there is of each.
/// 4. Match each food to a USDA row. The model picks from a short list; code drops a pick whose
///    figures are far off. Where nothing fits, the model's own figures stand in.
/// Code does all the sums. Only step 3 has to work: when another fails, the answer goes on without it.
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
        async let research = attempt { try await self.research(request) }
        async let sizes = measuresFirst && !request.photos.isEmpty ? attempt { try await measure(request) } : nil
        let answer = try await estimate(request, research: research, sizes: sizes, extraText: "")
        var analysis = try await meal(from: answer, request: request, research: research, sizes: sizes)
        if let scaleGrams = request.scaleGrams { analysis.items = MealAnalyzer.fit(analysis.items, toGrams: scaleGrams) }
        return analysis
    }

    /// Runs a step the answer can do without. Nil when it fails; still throws at a usage limit or when the user cancels.
    private func attempt<Answer: Sendable>(_ step: @Sendable () async throws -> Answer?) async throws -> Answer? {
        do { return try await step() } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            // At a usage limit the meal waits in `MealQueue` for a full answer.
            if case .rateLimited = error as? ModelError { throw error }
            return nil
        }
    }

    /// Applies the user's correction ("it was turkey, not beef", "half the rice") to an earlier answer.
    /// Servings and share eaten stay as set on the meal. `request` has the details as they are now: what rests on one that
    /// changed is looked up or measured again.
    public func refine(_ change: Modification, request: MealRequest) async throws -> MealAnalysis {
        async let place: Research? = change.changes(.place) ? attempt { try await self.research(request) } : change.meal.research
        async let scene: MeasuredScene? = !change.changes(.size) ? change.meal.sizes
            : measuresFirst && !request.photos.isEmpty ? attempt { try await measure(request) } : nil
        let (research, sizes) = try await (place, scene)
        let answer = try await estimate(request, research: research, sizes: sizes, extraText: "\(Prompts.refineNote)\n\(change.text)")
        let refined = try await meal(from: answer, request: request, research: research, sizes: sizes)
        return try MealAnalyzer.merge(refined, answers: answer.items, with: change, request: request)
    }

    /// Joins the answer to a correction with the earlier meal, which keeps what the user did not touch.
    private static func merge(
        _ answer: MealAnalysis, answers: [EstimateAnswer.Item], with change: Modification, request: MealRequest
    ) throws -> MealAnalysis {
        let (earlier, correction) = (change.meal, change.words)
        guard !answers.isEmpty || earlier.items.isEmpty else { throw ModelError.badAnswer("The correction came back with no food.") }
        var refined = answer
        refined.items = keep(earlier.items, in: refined.items, answers: answers, correction: correction)
        refined.servings = earlier.servings
        refined.shareEaten = earlier.shareEaten
        // The user's words outrank the scale. Without a number in them, a small gap is only rounding, and a new weight counts in full.
        if let scaleGrams = request.scaleGrams, !correction.contains(where: \.isNumber),
           change.changes(.weight) || abs(refined.items.reduce(0) { $0 + $1.grams } - scaleGrams) <= 0.05 * scaleGrams {
            refined.items = fit(refined.items, toGrams: scaleGrams)
        }
        return refined
    }

    static func describe(_ analysis: MealAnalysis) -> String {
        let items = analysis.items.map { "- \(oneLine($0.name)): \(whole($0.grams)) g, \(whole($0.per100.kcal)) kcal per 100 g" }
        return "Earlier answer, \(oneLine(analysis.title)):\n\(items.joined(separator: "\n"))"
    }

    /// Items that keep their name keep their id. They also keep figures from a barcode, the user or a
    /// published page, unless the user named the item and the model changed its calories.
    private static func keep(
        _ earlier: [MealItem], in items: [MealItem], answers: [EstimateAnswer.Item], correction: String
    ) -> [MealItem] {
        var earlier = earlier
        let correction = correction.lowercased()
        return zip(items, answers).map { item, answer in
            guard let index = earlier.firstIndex(where: { $0.name.lowercased() == item.name.lowercased() }) else { return item }
            let old = earlier.remove(at: index)
            var kept = item
            kept.id = old.id
            switch (old.source, item.source) {
            case (.usda, _), (.modelEstimate, _), (.published, .published): return kept
            case (.barcode, _), (.user, _), (.published, _): break
            }
            let isNamed = old.name.lowercased().split { !$0.isLetter }.contains { $0.count > 2 && correction.contains($0) }
            if !isNamed || whole(answer.per100.kcal) == whole(old.per100.kcal) {
                kept.per100 = old.per100
                kept.source = old.source
            }
            return kept
        }
    }

    /// A whole number as text. `Int` would crash on NaN or a huge value.
    private static func whole(_ value: Double) -> String { String(format: "%.0f", value.rounded()) }

    /// Keeps outside text on its own line, so it can't pose as another part of the prompt.
    private static func oneLine(_ text: String) -> String { text.split(whereSeparator: \.isNewline).joined(separator: " ") }

    /// Looks the place up. Returns nil when the user named none, or when look-ups are off.
    public func research(_ request: MealRequest) async throws -> Research? {
        guard looksUpPlaces, let place = try await place(in: request) else { return nil }
        var named = request
        named.place = place
        let reply = try await client.answer(ModelRequest(
            system: Prompts.research, userText: named.contextText, photos: request.photos,
            schemaJson: Prompts.researchSchema, allowsWeb: true, effort: effort))
        do { return try JSONDecoder().decode(Research.self, from: reply.json).onlyWebFacts } catch {
            throw ModelError.badAnswer("research: \(error)")
        }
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
        return (try? JSONDecoder().decode(MeasuredScene.self, from: reply.json))?.plausible
    }

    private func text(for scene: MeasuredScene) -> String {
        func short(_ value: Double) -> String { String(format: "%.1f", value) }
        let foods = scene.foods.map { food in
            "- \(food.name): \(short(food.lengthCm)) x \(short(food.widthCm)) cm, \(short(food.heightCm)) cm high, about \(MealAnalyzer.whole(food.volumeMl)) ml of food"
        }.joined(separator: "\n")
        let vessel = scene.vesselWidthCm.map { "The vessel is about \(short($0)) cm wide. " } ?? ""
        return "Sizes measured from the photo in an earlier step (take these as the scale; correct one only if the photo plainly shows it is wrong). \(vessel)\n\(foods)"
    }

    private func estimate(_ request: MealRequest, research: Research?, sizes: MeasuredScene?, extraText: String) async throws -> EstimateAnswer {
        var text = request.contextText
        if let research {
            text += "\n\nResearch on the place\(research.isConfirmed ? "" : " (not confirmed)"): \(MealAnalyzer.oneLine(research.summary))\n"
            text += research.facts.map { "- \(MealAnalyzer.oneLine($0.text)) [\($0.url)]" }.joined(separator: "\n")
        }
        if let sizes { text += "\n\n\(self.text(for: sizes))" }
        if !extraText.isEmpty { text += "\n\n\(extraText)" }
        let reply = try await client.answer(ModelRequest(
            system: Prompts.estimate, userText: text, photos: request.photos, schemaJson: Prompts.estimateSchema, effort: effort))
        do {
            var answer = try JSONDecoder().decode(EstimateAnswer.self, from: reply.json)
            answer.items.removeAll { !($0.grams > 0) }
            return answer
        } catch { throw ModelError.badAnswer("estimate: \(error)") }
    }

    private func meal(
        from answer: EstimateAnswer, request: MealRequest, research: Research?, sizes: MeasuredScene?
    ) async throws -> MealAnalysis {
        let rows = matchesFoodTable ? try await attempt { try await pickRows(answer.items) } : nil
        return meal(from: answer, rows: rows, request: request, research: research, sizes: sizes)
    }

    /// Turns a routine's one answer into a meal. A routine can't be asked again cheaply, so code picks the USDA rows.
    func meal(fromRoutine answer: RoutineAnswer, request: MealRequest, correcting change: Modification? = nil) throws -> MealAnalysis {
        var estimate = answer.estimate
        estimate.items.removeAll { !($0.grams > 0) }
        let rows = matchesFoodTable ? estimate.items.map { likelyRow(for: $0) } : nil
        var analysis = meal(
            from: estimate, rows: rows, request: request, research: answer.research?.onlyWebFacts ?? (change?.changes(.place) == true ? nil : change?.meal.research),
            sizes: answer.sizes?.plausible ?? (change?.changes(.size) == true ? nil : change?.meal.sizes))
        if let change { return try Self.merge(analysis, answers: estimate.items, with: change, request: request) }
        if let scaleGrams = request.scaleGrams { analysis.items = MealAnalyzer.fit(analysis.items, toGrams: scaleGrams) }
        return analysis
    }

    /// The USDA row that fits the search phrase well and agrees with the model's own figures.
    private func likelyRow(for item: EstimateAnswer.Item) -> Food? {
        let own = item.per100.nutrients
        return database.rankedSearch(item.usdaQuery, limit: 12)
            .filter { $0.score >= 0.7 }
            .map { (food: $0.food, score: $0.score - 0.4 * MealAnalyzer.distance($0.food.per100, own)) }
            .filter { MealAnalyzer.distance($0.food.per100, own) <= 1 }
            .max { $0.score < $1.score }?.food
    }

    private func meal(
        from answer: EstimateAnswer, rows: [Food?]?, request: MealRequest, research: Research?, sizes: MeasuredScene?
    ) -> MealAnalysis {
        let items = answer.items.enumerated().map { item(from: $1, row: rows?[$0], research: research) }
        // Some replies give a percent: 70 for 0.7.
        func share(_ value: Double) -> Double { min(1, max(0, value > 2 ? value / 100 : value)) }
        return MealAnalysis(
            title: answer.title, items: items, shareEaten: min(1, max(0, request.shareEaten)),
            confidence: share(answer.confidence), research: research, sizes: sizes,
            kind: HealthScore.Kind(rawValue: answer.kind) ?? .food, plantShare: share(answer.plantShare))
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
            name: answer.name, grams: grams, gramsLow: min(grams, max(0, answer.gramsLow)),
            gramsHigh: max(grams, min(answer.gramsHigh, 10_000)), per100: per100, source: source, isHidden: answer.isHidden, reason: answer.reason)
    }

    /// Takes published figures only from a page the research step read about the right place, and only
    /// when they fit the model's own. Half or double means another amount: a whole tray, or 100 g.
    private func publishedPer100(
        _ answer: EstimateAnswer.Item, grams: Double, research: Research?, own: Nutrients
    ) -> (values: Nutrients, source: NutritionSource)? {
        func page(_ url: String) -> String { url.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }
        guard let kcal = answer.publishedKcal, let url = answer.publishedUrl, kcal >= 0, kcal / grams <= 9.2,
              let research, research.isConfirmed, let fact = research.facts.first(where: { page($0.url) == page(url) })
        else { return nil }
        let kcalPer100 = kcal * 100 / grams
        let ownScale = own.kcal > 0 ? kcalPer100 / own.kcal : 1
        // For black coffee and the like, a big ratio is still a small gap.
        guard (ownScale > 0.5 && ownScale < 2) || abs(kcalPer100 - own.kcal) <= 25 else { return nil }
        var values = own.scaled(by: ownScale)
        values.kcal = kcalPer100
        func replace(_ value: inout Double, with published: Double?) {
            if let published, (0...100).contains(published * 100 / grams) { value = published * 100 / grams }
        }
        replace(&values.protein, with: answer.publishedProtein)
        replace(&values.carbs, with: answer.publishedCarbs)
        replace(&values.fat, with: answer.publishedFat)
        return (values.limitedPer100, .published(url: fact.url))
    }

    /// 0 for the same make-up; above 1 means too far apart to be the same food.
    static func distance(_ row: Nutrients, _ own: Nutrients) -> Double {
        let energyGap = abs(row.kcal - own.kcal) / max(25, 0.3 * own.kcal)
        let macroGap = (4 * abs(row.protein - own.protein) + 4 * abs(row.carbs - own.carbs) + 9 * abs(row.fat - own.fat))
            / max(60, 0.7 * own.kcal)
        return max(energyGap, macroGap)
    }
}

private extension Nutrients {
    /// Holds each amount to what fits in 100 g. Pure salt has 38,758 mg of sodium.
    var limitedPer100: Nutrients {
        func limit(_ value: Double, to top: Double = 100) -> Double { min(top, max(0, value)) }
        return Nutrients(
            kcal: kcal, protein: limit(protein), carbs: limit(carbs), fat: limit(fat), fiber: fiber.map { limit($0) },
            sugar: sugar.map { limit($0) }, saturatedFat: saturatedFat.map { limit($0) }, sodium: sodium.map { limit($0, to: 38_758) })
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
                kcal: min(902, max(0, kcal)), protein: protein, carbs: carbs, fat: fat, fiber: fiber, sugar: sugar,
                saturatedFat: saturatedFat, sodium: sodium).limitedPer100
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
}
