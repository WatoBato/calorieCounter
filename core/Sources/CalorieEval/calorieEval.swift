import CalorieCore
import Foundation

@main
struct CalorieEval {
    static let usage = """
        calorieEval search <words>
        calorieEval analyze [--photo file] [--note text] [--place text] [--dimensions text] [--grams n]
        calorieEval label --photo file
        calorieEval routinePrompt --relay url
        calorieEval routineUpload [--photo file] [--note text]
        calorieEval routineReply --file relayReply.json [--note text]
        calorieEval routine --relay url [--photo file] [--note text]   signIn token in RELAY_SIGN_IN, routine in ROUTINE_ID and ROUTINE_TOKEN
        calorieEval bench --manifest file --arm direct|oneLook|photo|note|place|sizes|weight --out file [--jobs n] [--limit n]
        Options for both AI commands: --model id, --effort low|medium|high
        """

    static func main() async throws {
        let words = Array(CommandLine.arguments.dropFirst())
        guard let command = words.first else { return print(usage) }
        var options: [String: String] = [:]
        var index = 1
        while index + 1 < words.count, words[index].hasPrefix("--") {
            options[String(words[index].dropFirst(2))] = words[index + 1]
            index += 2
        }
        let client = ClaudeCliClient(model: options["model"] ?? "claude-opus-5-6")
        let effort = options["effort"].flatMap(ModelRequest.Effort.init) ?? .medium
        switch command {
        case "search":
            for hit in FoodDatabase.bundled.rankedSearch(words.dropFirst().joined(separator: " "), limit: 8) {
                print(hit.food.id, hit.food.name, "| \(hit.food.per100.kcal) kcal |", String(format: "%.2f", hit.score))
            }
        case "analyze":
            let request = MealRequest(
                photos: try options["photo"].map { [try loadPhoto($0)] } ?? [], note: options["note"] ?? "", place: options["place"] ?? "",
                dimensions: options["dimensions"] ?? "", knownGrams: options["grams"].flatMap(Double.init))
            let analysis = try await MealAnalyzer(client: client, effort: effort).analyze(request)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(analysis), as: UTF8.self))
            print("Total: \(Int(analysis.total.kcal)) kcal, likely \(Int(analysis.kcalRange.lowerBound)) to \(Int(analysis.kcalRange.upperBound))")
        case "routinePrompt":
            guard let relay = options["relay"].flatMap(URL.init) else { return print(usage) }
            print(RoutineClient.setupPrompt(relay: relay))
        case "routineUpload":
            let request = MealRequest(photos: try options["photo"].map { [try loadPhoto($0)] } ?? [], note: options["note"] ?? "")
            FileHandle.standardOutput.write(try RoutineClient.upload(request))
        case "routineReply":
            guard let file = options["file"] else { return print(usage) }
            let reply = try Data(contentsOf: URL(fileURLWithPath: file))
            guard let meal = try RoutineClient.meal(from: reply, request: MealRequest(note: options["note"] ?? "")) else { return print("waiting") }
            print("\(meal.title): \(Int(meal.total.kcal)) kcal, \(Int(meal.totalGrams)) g, range \(Int(meal.kcalRange.lowerBound)) to \(Int(meal.kcalRange.upperBound))")
            for item in meal.items { print("  \(item.name) \(Int(item.grams)) g \(Int(item.nutrients.kcal)) kcal \(item.source)") }
        case "routine":
            let environment = ProcessInfo.processInfo.environment
            guard let relay = options["relay"].flatMap(URL.init), let signIn = environment["RELAY_SIGN_IN"],
                  let id = environment["ROUTINE_ID"], let token = environment["ROUTINE_TOKEN"]
            else { return print(usage) }
            let request = MealRequest(photos: try options["photo"].map { [try loadPhoto($0)] } ?? [], note: options["note"] ?? "")
            let routine = RoutineClient(routine: .init(id: id, token: token), relay: relay) { signIn }
            let start = Date()
            let meal = try await routine.start(request)
            while Date().timeIntervalSince(start) < 900 {
                try await Task.sleep(for: .seconds(5))
                if let analysis = try await routine.collect(meal, request: request) {
                    await routine.discard(meal)
                    print("\(analysis.title): \(Int(analysis.total.kcal)) kcal after \(Int(Date().timeIntervalSince(start))) s")
                    return
                }
            }
            print("no answer after 15 minutes")
        case "label":
            guard let path = options["photo"] else { return print(usage) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            print(String(decoding: try encoder.encode(try await LabelReader(client: client).read(try loadPhoto(path))), as: UTF8.self))
        case "bench":
            guard let manifest = options["manifest"], let arm = options["arm"].flatMap(Arm.init), let output = options["out"] else { return print(usage) }
            try await runBench(
                manifest: manifest, arm: arm, output: output, jobs: options["jobs"].flatMap(Int.init) ?? 4,
                limit: options["limit"].flatMap(Int.init), client: client, effort: effort)
        default: print(usage)
        }
    }
}
