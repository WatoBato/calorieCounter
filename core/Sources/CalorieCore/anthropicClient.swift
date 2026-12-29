import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Asks Claude over the Messages API. https://platform.claude.com/docs/en/api/messages
public struct AnthropicClient: ModelClient {
    public let model: String
    private let address: URL
    /// A closure, so that printing or dumping the client can't show the key.
    private let apiKey: @Sendable () -> String
    private let transport: any HttpTransport
    private let sleep: @Sendable (Double) async throws -> Void

    private static let maxRetries = 2
    private static let maxResumes = 5
    private static let maxWebUses = 5
    /// Past this wait, the caller should tell the user instead.
    private static let longestWait = 60.0
    /// Being offline is not here: the user should hear that at once. The last two are how Linux reports a dropped line.
    private static let passingFaults: Set<URLError.Code> = [
        .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .badServerResponse, .unknown,
    ]

    /// `address` can point at a server of the user's own that speaks the same API. `sleep` waits the given seconds before a retry.
    public init(
        apiKey: String, model: String = "claude-opus-5-6", address: URL = URL(string: "https://api.anthropic.com/v1")!, transport: any HttpTransport = URLSessionTransport(),
        sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = { trimmedKey }
        self.model = model
        self.address = address
        self.transport = transport
        self.sleep = sleep
    }

    public func answer(_ request: ModelRequest) async throws -> ModelReply {
        var messages: [[String: Any]] = [["role": "user", "content": AnthropicClient.userContent(request)]]
        var container: String?
        var resumes = 0
        var schemaRetriesLeft = AnthropicClient.maxRetries
        var reply = ModelReply(json: Data())

        while true {
            // While Claude thinks, pings can be 30 seconds apart.
            var call = try urlRequest(path: "messages", timeout: 90)
            call.httpMethod = "POST"
            call.setValue("application/json", forHTTPHeaderField: "content-type")
            call.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            call.httpBody = try body(request, messages: messages, container: container)
            let message = try await send(call)
            let content = message["content"] as? [[String: Any]] ?? []
            AnthropicClient.addUsage(message["usage"] as? [String: Any] ?? [:], to: &reply)

            switch message["stop_reason"] as? String {
            case "end_turn":
                reply.json = try AnthropicClient.lastJson(in: content)
                return reply
            case "pause_turn":
                guard resumes < AnthropicClient.maxResumes else { throw ModelError.badAnswer("The web research did not finish.") }
                resumes += 1
                messages.append(["role": "assistant", "content": AnthropicClient.resendable(content)])
                container = (message["container"] as? [String: Any])?["id"] as? String ?? container
            case "schema_enforcement_failed":
                guard schemaRetriesLeft > 0 else { throw ModelError.badAnswer("The answer did not match the schema.") }
                try await sleep(AnthropicClient.backOff(schemaRetriesLeft))
                schemaRetriesLeft -= 1
            case "refusal": throw ModelError.refused
            case "max_tokens": throw ModelError.badAnswer("The answer was cut off.")
            case let reason: throw ModelError.badAnswer("The answer stopped early: \(reason ?? "no stop reason").")
            }
        }
    }

    /// Asks for the model's details, which costs no tokens. Throws `badKey` when the key is wrong,
    /// and `server(status: 404, ...)` when the key can't use this model.
    public func checkKey() async throws {
        _ = try await send(urlRequest(path: "models/\(model)", timeout: 30))
    }

    // MARK: Request

    private func urlRequest(path: String, timeout: TimeInterval) throws -> URLRequest {
        guard !apiKey().isEmpty else { throw ModelError.missingKey }
        var request = URLRequest(url: address.appendingPathComponent(path))
        request.timeoutInterval = timeout
        request.setValue(apiKey(), forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        return request
    }

    private func body(_ request: ModelRequest, messages: [[String: Any]], container: String?) throws -> Data {
        var fields: [String: Any] = [
            "model": model, "max_tokens": 16000, "stream": true, "fallbacks": "default", "system": request.system, "messages": messages,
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

    /// Reads plain JSON, or joins a stream into the message it spells out. Gives the error's JSON if the stream
    /// holds one, and nil if the body broke off. https://platform.claude.com/docs/en/build-with-claude/streaming
    private static func readReply(_ body: Data) -> [String: Any]? {
        if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] { return json }
        var message: [String: Any] = [:], usage: [String: Any] = [:], content: [[String: Any]] = []
        for line in body.split(separator: UInt8(ascii: "\n")) where line.starts(with: "data:".utf8) {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5))) as? [String: Any] else { return nil }
            switch event["type"] as? String {
            case "error": return event
            case "message_start":
                message = event["message"] as? [String: Any] ?? [:]
                usage = message["usage"] as? [String: Any] ?? [:]
            case "content_block_start": content.append(event["content_block"] as? [String: Any] ?? [:])
            case "content_block_delta":
                guard let index = event["index"] as? Int, content.indices.contains(index),
                      let delta = event["delta"] as? [String: Any] else { continue }
                for field in ["text", "thinking", "signature", "partial_json"] {
                    guard let piece = delta[field] as? String else { continue }
                    content[index][field] = (content[index][field] as? String ?? "") + piece
                }
                if let citation = delta["citation"] {
                    content[index]["citations"] = (content[index]["citations"] as? [Any] ?? []) + [citation]
                }
            case "message_delta":
                // The counts are running totals. Null means no news.
                message.merge(event["delta"] as? [String: Any] ?? [:]) { $1 is NSNull ? $0 : $1 }
                usage.merge(event["usage"] as? [String: Any] ?? [:]) { $1 is NSNull ? $0 : $1 }
            case "message_stop":
                for index in content.indices {
                    guard let text = content[index].removeValue(forKey: "partial_json") as? String,
                          let input = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { continue }
                    content[index]["input"] = input
                }
                message["content"] = content
                message["usage"] = usage
                return message
            default: continue
            }
        }
        return nil
    }

    /// When a fallback model takes over partway through a stream, the API won't take back all that came before it.
    /// https://platform.claude.com/docs/en/build-with-claude/refusals-and-fallback/server-side-fallback/responses#send-the-turn-back
    private static func resendable(_ content: [[String: Any]]) -> [[String: Any]] {
        guard let handover = content.lastIndex(where: { $0["type"] as? String == "fallback" }) else { return content }
        let finishedCalls = Set(content.compactMap { $0["tool_use_id"] as? String })
        return content[..<handover].filter { block in
            switch block["type"] as? String {
            case "thinking", "redacted_thinking", "connector_text": false
            case "server_tool_use": finishedCalls.contains(block["id"] as? String ?? "")
            default: true
            }
        } + content[handover...]
    }

    /// With web tools, earlier text blocks are talk between searches. Only the last one is the answer.
    private static func lastJson(in content: [[String: Any]]) throws -> Data {
        guard let text = content.last(where: { $0["type"] as? String == "text" })?["text"] as? String else {
            throw ModelError.badAnswer("The reply had no text.")
        }
        let json = Data(text.utf8)
        guard (try? JSONSerialization.jsonObject(with: json)) != nil else { throw ModelError.badAnswer("The answer was not JSON.") }
        return json
    }

    /// Adds up every attempt. The top-level counts leave out a model that declined before a fallback answered;
    /// `iterations` has them all. `input_tokens` leaves out cached tokens, so they are added here.
    private static func addUsage(_ usage: [String: Any], to reply: inout ModelReply) {
        let iterations = usage["iterations"] as? [[String: Any]] ?? []
        for attempt in iterations.isEmpty ? [usage] : iterations {
            for field in ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"] {
                reply.inputTokens += attempt[field] as? Int ?? 0
            }
            reply.outputTokens += attempt["output_tokens"] as? Int ?? 0
        }
        reply.webSearches += (usage["server_tool_use"] as? [String: Any])?["web_search_requests"] as? Int ?? 0
    }

    // MARK: Sending

    /// Sends until it works, this request's retries run out, or the error is one a retry can't fix.
    /// https://platform.claude.com/docs/en/api/errors#retries
    private func send(_ request: URLRequest) async throws -> [String: Any] {
        var retriesLeft = AnthropicClient.maxRetries
        while true {
            try Task.checkCancellation()
            let failure: ModelError, canRetry: Bool
            var wait = AnthropicClient.backOff(retriesLeft)
            do {
                let (data, response) = try await transport.send(request)
                let reply = AnthropicClient.readReply(data)
                let error = reply?["error"] as? [String: Any]
                var status = response.statusCode
                if (200..<300).contains(status) {
                    guard let reply else { throw URLError(.networkConnectionLost) }
                    guard let error else { return reply }
                    status = AnthropicClient.status(ofStreamError: error["type"] as? String)
                }
                // The monthly spend cap also comes as a 429, but lasts until the date in its message.
                let isSpendCap = (error?["details"] as? [String: Any])?["error_code"] as? String == "enforced_spend_limit_reached"
                let retryAfter = response.value(forHTTPHeaderField: "retry-after").flatMap(Double.init).map { max(0, $0) }
                let advice = response.value(forHTTPHeaderField: "x-should-retry")
                failure = switch status {
                case 401: .badKey
                case 429 where !isSpendCap: .rateLimited(retryAfter: retryAfter)
                case 529: .overloaded
                default: .server(status: status, message: hidingKey(error?["message"] as? String ?? "HTTP \(status)"))
                }
                wait = retryAfter ?? wait
                canRetry = !isSpendCap && advice != "false" && (advice == "true" || [408, 409, 429].contains(status) || status >= 500)
            } catch {
                let code = (error as? URLError)?.code
                if error is CancellationError || code == .cancelled { throw CancellationError() }
                failure = .network(hidingKey(error.localizedDescription))
                canRetry = code.map(AnthropicClient.passingFaults.contains) ?? false
            }
            guard canRetry, retriesLeft > 0, wait <= AnthropicClient.longestWait else { throw failure }
            try await sleep(wait)
            retriesLeft -= 1
        }
    }

    /// An error partway through a stream comes after the 200, so its type stands in for the status.
    private static func status(ofStreamError type: String?) -> Int {
        switch type {
        case "invalid_request_error": 400
        case "rate_limit_error": 429
        case "timeout_error": 504
        case "overloaded_error": 529
        default: 500
        }
    }

    /// 1 second before the first retry, 4 before the second.
    private static func backOff(_ retriesLeft: Int) -> Double { retriesLeft == maxRetries ? 1 : 4 }

    private func hidingKey(_ text: String) -> String { text.replacingOccurrences(of: apiKey(), with: "[key]") }
}
