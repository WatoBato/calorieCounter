import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Asks Claude over the Messages API. https://platform.claude.com/docs/en/api/messages
public struct AnthropicClient: ModelClient {
    public let model: String
    /// A closure, so that printing or dumping the client can't show the key.
    private let apiKey: @Sendable () -> String
    private let transport: any HttpTransport
    private let sleep: @Sendable (Double) async throws -> Void

    private static let maxRetries = 2
    private static let maxResumes = 5
    private static let maxWebUses = 5
    /// Past this wait, the caller should tell the user instead.
    private static let longestWait = 60.0

    /// `sleep` waits the given seconds before a retry.
    public init(
        apiKey: String, model: String = "claude-opus-5-6", transport: any HttpTransport = URLSessionTransport(),
        sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = { trimmedKey }
        self.model = model
        self.transport = transport
        self.sleep = sleep
    }

    public func answer(_ request: ModelRequest) async throws -> ModelReply {
        var messages: [[String: Any]] = [["role": "user", "content": AnthropicClient.userContent(request)]]
        var container: String?
        var resumes = 0
        var retriesLeft = AnthropicClient.maxRetries
        var reply = ModelReply(json: Data())

        while true {
            var call = try urlRequest(path: "messages", timeout: 300)
            call.httpMethod = "POST"
            call.setValue("application/json", forHTTPHeaderField: "content-type")
            call.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            call.httpBody = try body(request, messages: messages, container: container)
            let data = try await send(call, retriesLeft: &retriesLeft)
            guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ModelError.badAnswer("The reply was not JSON.")
            }
            let content = message["content"] as? [[String: Any]] ?? []
            AnthropicClient.addUsage(message["usage"] as? [String: Any] ?? [:], to: &reply)

            switch message["stop_reason"] as? String {
            case "end_turn":
                reply.json = try AnthropicClient.lastJson(in: content)
                return reply
            case "pause_turn":
                guard resumes < AnthropicClient.maxResumes else { throw ModelError.badAnswer("The web research did not finish.") }
                resumes += 1
                messages.append(["role": "assistant", "content": content])
                container = (message["container"] as? [String: Any])?["id"] as? String ?? container
            case "schema_enforcement_failed":
                guard retriesLeft > 0 else { throw ModelError.badAnswer("The answer did not match the schema.") }
                try await sleep(AnthropicClient.backOff(retriesLeft))
                retriesLeft -= 1
            case "refusal": throw ModelError.refused
            case "max_tokens": throw ModelError.badAnswer("The answer was cut off.")
            case let reason: throw ModelError.badAnswer("The answer stopped early: \(reason ?? "no stop reason").")
            }
        }
    }

    /// Asks for the model's details, which costs no tokens. Throws `badKey` when the key is wrong,
    /// and `server(status: 404, ...)` when the key can't use this model.
    public func checkKey() async throws {
        var retriesLeft = AnthropicClient.maxRetries
        _ = try await send(urlRequest(path: "models/\(model)", timeout: 30), retriesLeft: &retriesLeft)
    }

    // MARK: Request

    private func urlRequest(path: String, timeout: TimeInterval) throws -> URLRequest {
        guard !apiKey().isEmpty else { throw ModelError.missingKey }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1")!.appendingPathComponent(path))
        request.timeoutInterval = timeout
        request.setValue(apiKey(), forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        return request
    }

    private func body(_ request: ModelRequest, messages: [[String: Any]], container: String?) throws -> Data {
        var fields: [String: Any] = [
            "model": model, "max_tokens": 16000, "fallbacks": "default", "system": request.system, "messages": messages,
        ]
        if let container { fields["container"] = container }
        if request.allowsWeb {
            fields["tools"] = [
                ["type": "web_search_20260318", "name": "web_search", "max_uses": AnthropicClient.maxWebUses],
                ["type": "web_fetch_20260318", "name": "web_fetch", "max_uses": AnthropicClient.maxWebUses],
            ]
        }
        // Claude writes the answer in the order of the schema's properties, and JSONSerialization would
        // shuffle them. So the schema goes in as text.
        let outputConfig = #"{"output_config":{"effort":"\#(request.effort.rawValue)","format":{"type":"json_schema","schema":\#(request.schemaJson)}},"#
        return try Data(outputConfig.utf8) + JSONSerialization.data(withJSONObject: fields, options: .sortedKeys).dropFirst()
    }

    private static func userContent(_ request: ModelRequest) -> [[String: Any]] {
        let photos: [[String: Any]] = request.photos.map { photo in
            ["type": "image", "source": ["type": "base64", "media_type": photo.mediaType.rawValue, "data": photo.data.base64EncodedString()]]
        }
        return photos + [["type": "text", "text": request.userText]]
    }

    // MARK: Reply

    /// With web tools, earlier text blocks are talk between searches. Only the last one is the answer.
    private static func lastJson(in content: [[String: Any]]) throws -> Data {
        guard let text = content.last(where: { $0["type"] as? String == "text" })?["text"] as? String else {
            throw ModelError.badAnswer("The reply had no text.")
        }
        let json = Data(text.utf8)
        guard (try? JSONSerialization.jsonObject(with: json)) != nil else { throw ModelError.badAnswer("The answer was not JSON.") }
        return json
    }

    /// Adds up every billed call. `input_tokens` leaves out cached tokens, so they are added here.
    private static func addUsage(_ usage: [String: Any], to reply: inout ModelReply) {
        for field in ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"] {
            reply.inputTokens += usage[field] as? Int ?? 0
        }
        reply.outputTokens += usage["output_tokens"] as? Int ?? 0
        reply.webSearches += (usage["server_tool_use"] as? [String: Any])?["web_search_requests"] as? Int ?? 0
    }

    // MARK: Sending

    /// Sends until it works, `retriesLeft` runs out, or the error is one a retry can't fix.
    private func send(_ request: URLRequest, retriesLeft: inout Int) async throws -> Data {
        while true {
            try Task.checkCancellation()
            let (data, response) = try await exchange(request)
            let status = response.statusCode
            if (200..<300).contains(status) { return data }

            let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
            let retryAfter = response.value(forHTTPHeaderField: "retry-after").flatMap(Double.init).map { max(0, $0) }
            let failure: ModelError = switch status {
            case 401, 403: .badKey
            case 429: .rateLimited(retryAfter: retryAfter)
            case 529: .overloaded
            default: .server(status: status, message: hidingKey(error?["message"] as? String ?? "HTTP \(status)"))
            }
            let wait = retryAfter ?? AnthropicClient.backOff(retriesLeft)
            // The monthly spend cap also comes as a 429, but lasts until the cap resets.
            let isSpendCap = (error?["details"] as? [String: Any])?["error_code"] as? String == "enforced_spend_limit_reached"
            let canRetry = (status == 429 && !isSpendCap || status >= 500)
                && response.value(forHTTPHeaderField: "x-should-retry") != "false" && wait <= AnthropicClient.longestWait
            guard canRetry, retriesLeft > 0 else { throw failure }
            try await sleep(wait)
            retriesLeft -= 1
        }
    }

    private func exchange(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do { return try await transport.send(request) } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw ModelError.network(hidingKey(error.localizedDescription))
        }
    }

    /// 1 second before the first retry, 4 before the second.
    private static func backOff(_ retriesLeft: Int) -> Double { retriesLeft == maxRetries ? 1 : 4 }

    private func hidingKey(_ text: String) -> String { text.replacingOccurrences(of: apiKey(), with: "[key]") }
}
