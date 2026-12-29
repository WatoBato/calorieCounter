import CalorieCore
import Foundation

/// Reaches Claude through the `claude` command, so the study can run without an API key.
/// Sends the same system prompt, photos, text and schema as `AnthropicClient`.
struct ClaudeCliClient: ModelClient {
    var model = "claude-opus-5-6"
    var timeout: TimeInterval = 600

    func answer(_ request: ModelRequest) async throws -> ModelReply {
        var lastError: any Error = ModelError.overloaded
        for attempt in 0..<3 {
            if attempt > 0 { try await Task.sleep(for: .seconds(5 * attempt * attempt)) }
            do { return try await askOnce(request) } catch { lastError = error }
        }
        throw lastError
    }

    private func askOnce(_ request: ModelRequest) async throws -> ModelReply {
        let content: [[String: Any]] = request.photos.map { photo in
            ["type": "image", "source": ["type": "base64", "media_type": photo.mediaType.rawValue, "data": photo.data.base64EncodedString()]]
        } + [["type": "text", "text": request.userText]]
        var input = try JSONSerialization.data(withJSONObject: ["type": "user", "message": ["role": "user", "content": content]])
        input.append(0x0A)
        let tools = request.allowsWeb ? "WebSearch,WebFetch" : ""
        var arguments = [
            "claude", "-p", "--model", model, "--effort", request.effort.rawValue, "--input-format", "stream-json",
            "--output-format", "stream-json", "--verbose", "--tools", tools, "--setting-sources", "", "--strict-mcp-config",
            "--no-session-persistence", "--system-prompt", request.system, "--json-schema", request.schemaJson,
        ]
        if request.allowsWeb { arguments += ["--allowedTools", tools] }
        let output = try await run(arguments, input: input)
        for line in output.split(separator: 0x0A).reversed() {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], event["type"] as? String == "result" else { continue }
            guard let answer = event["structured_output"], !(answer is NSNull) else {
                throw ModelError.badAnswer((event["result"] as? String ?? event["subtype"] as? String ?? "no answer").prefix(200).description)
            }
            let usage = event["usage"] as? [String: Any] ?? [:]
            func count(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
            let serverUse = usage["server_tool_use"] as? [String: Any]
            return ModelReply(
                json: try JSONSerialization.data(withJSONObject: answer),
                inputTokens: count("input_tokens") + count("cache_creation_input_tokens") + count("cache_read_input_tokens"),
                outputTokens: count("output_tokens"), webSearches: (serverUse?["web_search_requests"] as? NSNumber)?.intValue ?? 0)
        }
        throw ModelError.badAnswer("the claude command gave no result")
    }

    private func run(_ arguments: [String], input: Data) async throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("calorieEval-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let inputFile = folder.appendingPathComponent("input.jsonl"), outputFile = folder.appendingPathComponent("output.jsonl")
        try input.write(to: inputFile)
        try Data().write(to: outputFile)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        process.currentDirectoryURL = folder  // an empty folder, so the model sees nothing of this project
        process.standardInput = try FileHandle(forReadingFrom: inputFile)
        process.standardOutput = try FileHandle(forWritingTo: outputFile)
        process.standardError = FileHandle.nullDevice
        let limit = timeout
        nonisolated(unsafe) let running = process
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                do {
                    try running.run()
                    let stopper = DispatchWorkItem { running.terminate() }
                    DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: stopper)
                    running.waitUntilExit()
                    stopper.cancel()
                    continuation.resume(returning: try Data(contentsOf: outputFile))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}
