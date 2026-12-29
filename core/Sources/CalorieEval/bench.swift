import CalorieCore
import Foundation

/// What the model is told besides the photo.
enum Arm: String, CaseIterable {
    /// Photo only, one plain question, no USDA match: what a thin wrapper around an AI would do.
    case direct
    /// Photo only, full analyzer without the measuring step.
    case oneLook
    /// Photo only, full analyzer.
    case photo
    /// Photo plus the note in the manifest, web look-ups off.
    case note
    /// Photo plus note, web look-ups on.
    case place
    /// Photo plus measured sizes.
    case sizes
    /// Photo plus the total weight of the food.
    case weight
}

struct Truth: Codable, Sendable {
    var kcal, protein, carbs, fat: Double
    var grams: Double?
}

struct BenchCase: Decodable, Sendable {
    var id: String
    var image: String?
    var localImage: String?
    var truth: Truth?
    var kcal, grams, protein, carbs, fat: Double?
    var note, dimensions: String?
    var ingredients: [Ingredient]?

    struct Ingredient: Decodable, Sendable { var name: String }

    var target: Truth {
        truth ?? Truth(kcal: kcal ?? 0, protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0, grams: grams)
    }
}

struct BenchRow: Encodable {
    var id, arm: String
    var truth: Truth
    var estimate: Truth?
    var low, high, confidence: Double?
    var error: String?
    var seconds: Double
    var ingredientCount: Int?
    var analysis: MealAnalysis?
}

struct DirectAnswer: Decodable { var kcal, grams, protein, carbs, fat: Double }

let directSchema = """
    {"type":"object","additionalProperties":false,"required":["kcal","grams","protein","carbs","fat"],"properties":\
    {"kcal":{"type":"number"},"grams":{"type":"number"},"protein":{"type":"number"},"carbs":{"type":"number"},"fat":{"type":"number"}}}
    """

func loadPhoto(_ path: String) throws -> MealPhoto {
    let type: MealPhoto.MediaType = path.lowercased().hasSuffix("png") ? .png : path.lowercased().hasSuffix("webp") ? .webp : .jpeg
    return MealPhoto(data: try Data(contentsOf: URL(fileURLWithPath: path)), mediaType: type)
}

func runCase(_ item: BenchCase, arm: Arm, imageFolder: String, client: any ModelClient, effort: ModelRequest.Effort) async -> BenchRow {
    let start = Date()
    var row = BenchRow(id: item.id, arm: arm.rawValue, truth: item.target, seconds: 0, ingredientCount: item.ingredients?.count)
    do {
        let name = item.image ?? item.localImage ?? ""
        let photo = try loadPhoto(name.hasPrefix("/") ? name : imageFolder + "/" + name)
        if arm == .direct {
            let reply = try await client.answer(ModelRequest(
                system: "You estimate the nutrition of food in photos.",
                userText: "How many calories are in this meal? Give total kcal, grams of food, protein, carbs and fat in grams.",
                photos: [photo], schemaJson: directSchema, effort: effort))
            let answer = try JSONDecoder().decode(DirectAnswer.self, from: reply.json)
            row.estimate = Truth(kcal: answer.kcal, protein: answer.protein, carbs: answer.carbs, fat: answer.fat, grams: answer.grams)
        } else {
            var request = MealRequest(photos: [photo])
            if arm == .note || arm == .place { request.note = item.note ?? "" }
            if arm == .sizes { request.dimensions = item.dimensions ?? "" }
            if arm == .weight { request.knownGrams = item.target.grams }
            let analysis = try await MealAnalyzer(client: client, effort: effort, measuresFirst: arm != .oneLook, looksUpPlaces: arm == .place).analyze(request)
            let total = analysis.total
            row.estimate = Truth(kcal: total.kcal, protein: total.protein, carbs: total.carbs, fat: total.fat, grams: analysis.totalGrams)
            row.low = analysis.kcalRange.lowerBound
            row.high = analysis.kcalRange.upperBound
            row.confidence = analysis.confidence
            row.analysis = analysis
        }
    } catch { row.error = String(describing: error) }
    row.seconds = Date().timeIntervalSince(start)
    return row
}

/// Runs every case not yet in the output file, so a stopped run can be picked up again.
func runBench(manifest: String, arm: Arm, output: String, jobs: Int, limit: Int?, client: any ModelClient, effort: ModelRequest.Effort) async throws {
    let data = try Data(contentsOf: URL(fileURLWithPath: manifest))
    var cases = try JSONDecoder().decode([BenchCase].self, from: data)
    if let limit { cases = Array(cases.prefix(limit)) }
    if !FileManager.default.fileExists(atPath: output) { FileManager.default.createFile(atPath: output, contents: nil) }
    let done = Set(try String(contentsOfFile: output, encoding: .utf8).split(separator: "\n").compactMap { line in
        (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["id"] as? String
    })
    let waiting = cases.filter { !done.contains($0.id) }
    let file = try FileHandle(forWritingTo: URL(fileURLWithPath: output))
    try file.seekToEnd()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let folder = URL(fileURLWithPath: manifest).deletingLastPathComponent().path
    try await withThrowingTaskGroup(of: BenchRow.self) { group in
        var next = 0
        func addOne() {
            guard next < waiting.count else { return }
            let item = waiting[next]
            next += 1
            group.addTask { await runCase(item, arm: arm, imageFolder: folder, client: client, effort: effort) }
        }
        for _ in 0..<jobs { addOne() }
        var finished = 0
        while let row = try await group.next() {
            finished += 1
            file.write(try encoder.encode(row) + Data([0x0A]))
            let result = row.estimate.map { String(Int($0.kcal)) } ?? row.error ?? "?"
            FileHandle.standardError.write(Data("\(finished)/\(waiting.count) \(row.id) truth \(Int(row.truth.kcal)) got \(result)\n".utf8))
            addOne()
        }
    }
}
