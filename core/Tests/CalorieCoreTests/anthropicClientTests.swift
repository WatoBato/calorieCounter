import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CalorieCore

private let testKey = "test-key-123"

/// Hands out canned replies in order and keeps what was sent.
private actor FakeTransport: HttpTransport {
    enum Step {
        case reply(Int, String, [String: String] = [:])
        case fail(any Error)
    }

    private var steps: [Step]
    private(set) var requests: [URLRequest] = []

    init(_ steps: [Step]) { self.steps = steps }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !steps.isEmpty else { throw URLError(.resourceUnavailable) }
        switch steps.removeFirst() {
        case .fail(let error): throw error
        case .reply(let status, let body, let headers):
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
        }
    }
}

private func bodies(_ transport: FakeTransport) async throws -> [[String: Any]] {
    try await transport.requests.map { try #require(try JSONSerialization.jsonObject(with: $0.httpBody ?? Data()) as? [String: Any]) }
}

private actor SleepLog {
    private(set) var waits: [Double] = []
    func add(_ seconds: Double) { waits.append(seconds) }
}

private func sse(_ events: [[String: Any]]) -> String {
    events.map { event in
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: event), as: UTF8.self)
        return "event: \(event["type"]!)\ndata: \(json)\n\n"
    }.joined()
}

/// Streams a message the way the API does: text, signatures and tool inputs come in pieces after their block starts.
private func message(_ stopReason: String, content: String = "[]", usage: String = #"{"input_tokens":10,"output_tokens":5}"#, container: String? = nil) -> String {
    let blocks = try! JSONSerialization.jsonObject(with: Data(content.utf8)) as! [[String: Any]]
    let start: [String: Any] = [
        "id": "msg_1", "type": "message", "role": "assistant", "model": "claude-opus-5-6", "content": [Any](),
        "stop_reason": NSNull(), "stop_sequence": NSNull(), "usage": ["input_tokens": 9, "output_tokens": 1],
    ]
    var events: [[String: Any]] = [["type": "message_start", "message": start], ["type": "ping"]]
    for (index, block) in blocks.enumerated() {
        var empty = block, deltas: [[String: Any]] = []
        func split(_ text: String, type: String, field: String) {
            let half = text.count / 2
            deltas += [["type": type, field: String(text.prefix(half))], ["type": type, field: String(text.dropFirst(half))]]
        }
        if let text = block["text"] as? String { empty["text"] = ""; split(text, type: "text_delta", field: "text") }
        if let signature = block["signature"] as? String {
            empty["signature"] = ""
            deltas += [["type": "thinking_delta", "thinking": ""], ["type": "signature_delta", "signature": signature]]
        }
        if let input = block["input"] {
            empty["input"] = [String: Any]()
            split(String(decoding: try! JSONSerialization.data(withJSONObject: input), as: UTF8.self), type: "input_json_delta", field: "partial_json")
        }
        events.append(["type": "content_block_start", "index": index, "content_block": empty])
        events += deltas.map { ["type": "content_block_delta", "index": index, "delta": $0] }
        events.append(["type": "content_block_stop", "index": index])
    }
    let end: [String: Any] = ["stop_reason": stopReason, "stop_sequence": NSNull(), "container": container.map { ["id": $0] } ?? NSNull()]
    events.append(["type": "message_delta", "delta": end, "usage": try! JSONSerialization.jsonObject(with: Data(usage.utf8))])
    return sse(events + [["type": "message_stop"]])
}

private func apiError(_ type: String, _ text: String, details: String = "") -> String {
    #"{"type":"error","error":{"type":"\#(type)","message":"\#(text)"\#(details)},"request_id":"req_1"}"#
}

private let goodReply = message("end_turn", content: #"[{"type":"thinking","thinking":"","signature":"abc"},{"type":"text","text":"{\"kcal\":250}"}]"#)
private let question = ModelRequest(system: "You count calories.", userText: "One egg", schemaJson: #"{"type":"object"}"#)

private func makeClient(_ transport: FakeTransport, log: SleepLog = SleepLog(), key: String = testKey) -> AnthropicClient {
    AnthropicClient(apiKey: key, transport: transport, sleep: { await log.add($0) })
}

private func failure(_ steps: [FakeTransport.Step], ask: ModelRequest = question) async -> (error: ModelError?, calls: Int, waits: [Double]) {
    let transport = FakeTransport(steps), log = SleepLog()
    let error = await #expect(throws: ModelError.self) { try await makeClient(transport, log: log).answer(ask) }
    return (error, await transport.requests.count, await log.waits)
}

@Suite struct AnthropicClientTests {
    @Test func sendsPhotosThenTextWithSchemaAndEffort() async throws {
        let transport = FakeTransport([.reply(200, goodReply)])
        let ask = ModelRequest(
            system: "You count calories.", userText: "Lunch \"to go\"",
            photos: [MealPhoto(data: Data([1, 2, 3]), mediaType: .jpeg), MealPhoto(data: Data([255]), mediaType: .png)],
            schemaJson: #"{"type":"object","properties":{"zebra":{"type":"string"},"apple":{"type":"number"},"mango":{"type":"number"}}}"#,
            effort: .high)
        let reply = try await makeClient(transport).answer(ask)
        #expect(String(decoding: reply.json, as: UTF8.self) == #"{"kcal":250}"#)

        let request = try #require(await transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.httpMethod == "POST")
        #expect(request.timeoutInterval == 90)
        #expect(request.value(forHTTPHeaderField: "x-api-key") == testKey)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01")
        #expect(request.value(forHTTPHeaderField: "content-type") == "application/json")

        let body = try await bodies(transport)[0]
        #expect(body["model"] as? String == "claude-opus-5-6")
        #expect(body["max_tokens"] as? Int == 16000)
        #expect(body["stream"] as? Bool == true)
        #expect(body["fallbacks"] as? String == "default")
        #expect(body["system"] as? String == "You count calories.")
        #expect(body["tools"] == nil)
        #expect(body["container"] == nil)

        let output = try #require(body["output_config"] as? [String: Any])
        let format = try #require(output["format"] as? [String: Any])
        #expect(output["effort"] as? String == "high")
        #expect(format["type"] as? String == "json_schema")
        #expect((format["schema"] as? [String: Any])?["type"] as? String == "object")
        // The order of the properties sets the order Claude thinks and answers in.
        #expect(String(decoding: request.httpBody!, as: UTF8.self).contains(ask.schemaJson))

        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.count == 1)
        #expect(messages[0]["role"] as? String == "user")
        let content = try #require(messages[0]["content"] as? [[String: Any]])
        #expect(content.map { $0["type"] as? String } == ["image", "image", "text"])
        let sources = content.compactMap { $0["source"] as? [String: String] }
        #expect(sources == [
            ["type": "base64", "media_type": "image/jpeg", "data": "AQID"],
            ["type": "base64", "media_type": "image/png", "data": "/w=="],
        ])
        #expect(content[2]["text"] as? String == "Lunch \"to go\"")
    }

    @Test func resumesPausedResearchAndReadsTheLastText() async throws {
        let firstPause = #"[{"type":"thinking","thinking":"","signature":"s1"},{"type":"server_tool_use","id":"srvtoolu_1","name":"web_search","input":{"query":"cafe menu"}}]"#
        let secondPause = #"[{"type":"web_search_tool_result","tool_use_id":"srvtoolu_1","content":[]},{"type":"server_tool_use","id":"srvtoolu_2","name":"web_fetch","input":{"url":"https://example.com"}}]"#
        let last = #"[{"type":"text","text":"Found the menu."},{"type":"text","text":"{\"kcal\":410}"}]"#
        let transport = FakeTransport([
            .reply(200, message("pause_turn", content: firstPause, usage: #"{"input_tokens":100,"output_tokens":20,"server_tool_use":{"web_search_requests":2}}"#, container: "container_1")),
            .reply(200, message("pause_turn", content: secondPause, usage: #"{"input_tokens":30,"cache_read_input_tokens":100,"cache_creation_input_tokens":7,"output_tokens":10}"#)),
            .reply(200, message("end_turn", content: last, usage: #"{"input_tokens":50,"output_tokens":40,"server_tool_use":{"web_search_requests":1}}"#)),
        ])
        var ask = question
        ask.allowsWeb = true
        let reply = try await makeClient(transport).answer(ask)
        #expect(String(decoding: reply.json, as: UTF8.self) == #"{"kcal":410}"#)
        #expect(reply.inputTokens == 287) // 100 + (30 + 100 + 7) + 50
        #expect(reply.outputTokens == 70)
        #expect(reply.webSearches == 3)

        let sent = try await bodies(transport)
        #expect(sent.map { $0["container"] as? String } == [nil, "container_1", "container_1"])
        for body in sent {
            let tools = try #require(body["tools"] as? [[String: Any]])
            #expect(tools.map { $0["type"] as? String } == ["web_search_20260318", "web_fetch_20260318"])
            #expect(tools.map { $0["name"] as? String } == ["web_search", "web_fetch"])
            #expect(tools.map { $0["max_uses"] as? Int } == [5, 5])
        }
        let messages = try #require(sent[2]["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["user", "assistant", "assistant"])
        for (turn, original) in zip(messages.dropFirst(), [firstPause, secondPause]) {
            let expected = try JSONSerialization.jsonObject(with: Data(original.utf8)) as? NSArray
            #expect(turn["content"] as? NSArray == expected)
        }
    }

    @Test func givesUpAfterFiveResumes() async {
        let result = await failure(Array(repeating: .reply(200, message("pause_turn")), count: 10))
        #expect(result.error == .badAnswer("The web research did not finish."))
        #expect(result.calls == 6)
    }

    @Test func mapsStopReasons() async {
        #expect(await failure([.reply(200, message("refusal"))]).error == .refused)
        #expect(await failure([.reply(200, message("max_tokens", content: #"[{"type":"text","text":"{\"kc"}]"#))]).error == .badAnswer("The answer was cut off."))
        #expect(await failure([.reply(200, message("model_context_window_exceeded"))]).error
            == .badAnswer("The answer stopped early: model_context_window_exceeded."))
        #expect(await failure([.reply(200, message("end_turn"))]).error == .badAnswer("The reply had no text."))
        #expect(await failure([.reply(200, message("end_turn", content: #"[{"type":"text","text":"Sorry"}]"#))]).error == .badAnswer("The answer was not JSON."))
    }

    @Test func retriesASchemaMissWithTheSameRequest() async throws {
        let cut = message("schema_enforcement_failed", content: #"[{"type":"text","text":"{\"kc"}]"#)
        let transport = FakeTransport([.reply(200, cut), .reply(200, goodReply)]), log = SleepLog()
        let reply = try await makeClient(transport, log: log).answer(question)
        #expect(String(decoding: reply.json, as: UTF8.self) == #"{"kcal":250}"#)
        #expect(reply.outputTokens == 10) // The failed try is billed too.
        let requests = await transport.requests
        #expect(requests.count == 2)
        #expect(requests[0].httpBody == requests[1].httpBody)
        #expect(await log.waits == [1])

        let result = await failure([.reply(200, cut), .reply(200, cut), .reply(200, cut), .reply(200, goodReply)])
        #expect(result.error == .badAnswer("The answer did not match the schema."))
        #expect(result.calls == 3)
    }

    @Test func doesNotRetryErrorsARetryCannotFix() async {
        for (status, body, expected) in [
            (401, apiError("authentication_error", "invalid x-api-key"), ModelError.badKey),
            (403, apiError("permission_error", "Verify your identity to use this model."), .server(status: 403, message: "Verify your identity to use this model.")),
            (403, "<html>Blocked</html>", .server(status: 403, message: "HTTP 403")),
            (400, apiError("invalid_request_error", "max_tokens: Field required"), .server(status: 400, message: "max_tokens: Field required")),
            (404, "not json", .server(status: 404, message: "HTTP 404")),
            (429, apiError("rate_limit_error", "Access resumes on 2027-01-01.", details: #","details":{"error_code":"enforced_spend_limit_reached"}"#), .server(status: 429, message: "Access resumes on 2027-01-01.")),
        ] {
            let result = await failure([.reply(status, body), .reply(200, goodReply)])
            #expect(result.error == expected)
            #expect(result.calls == 1)
        }
    }

    @Test func retriesBusyServersTwiceThenReportsThem() async {
        let limited = FakeTransport.Step.reply(429, apiError("rate_limit_error", "slow down"), ["Retry-After": "12"])
        let limitedResult = await failure([limited, limited, limited, .reply(200, goodReply)])
        #expect(limitedResult.error == .rateLimited(retryAfter: 12))
        #expect(limitedResult.calls == 3)
        #expect(limitedResult.waits == [12, 12])

        let busyResult = await failure(Array(repeating: .reply(529, apiError("overloaded_error", "Overloaded")), count: 4))
        #expect(busyResult.error == .overloaded)
        #expect(busyResult.calls == 3)
        #expect(busyResult.waits == [1, 4])

        let brokenResult = await failure(Array(repeating: .reply(500, apiError("api_error", "Oops")), count: 4))
        #expect(brokenResult.error == .server(status: 500, message: "Oops"))
        #expect(brokenResult.calls == 3)
    }

    @Test func recoversFromOnePassingFault() async throws {
        let faults: [FakeTransport.Step] = [
            .reply(529, apiError("overloaded_error", "Overloaded")), .reply(408, ""), .reply(409, ""),
            .fail(URLError(.networkConnectionLost)), .fail(URLError(.timedOut)), .fail(URLError(.cannotConnectToHost)),
            .fail(URLError(.cannotFindHost)), .fail(URLError(.dnsLookupFailed)),
            .reply(200, ""), .reply(200, String(goodReply.dropLast(60))),
            .reply(200, String(goodReply.prefix(300)) + "\n\n" + sse([["type": "error", "error": ["type": "overloaded_error", "message": "Overloaded"]]])),
        ]
        for fault in faults {
            let transport = FakeTransport([fault, .reply(200, goodReply)]), log = SleepLog()
            let reply = try await makeClient(transport, log: log).answer(question)
            #expect(String(decoding: reply.json, as: UTF8.self) == #"{"kcal":250}"#)
            #expect(await log.waits == [1])
        }
        let lost = await failure(Array(repeating: .fail(URLError(.networkConnectionLost)), count: 4))
        guard case .network = lost.error else { Issue.record("Got \(String(describing: lost.error))"); return }
        #expect(lost.calls == 3)
    }

    @Test func reportsAnErrorInsideTheStream() async {
        for (type, expected, calls) in [
            ("overloaded_error", ModelError.overloaded, 3), ("rate_limit_error", .rateLimited(retryAfter: nil), 3),
            ("api_error", .server(status: 500, message: "Oops"), 3), ("invalid_request_error", .server(status: 400, message: "Oops"), 1),
        ] {
            let broken = sse([["type": "ping"], ["type": "error", "error": ["type": type, "message": "Oops"]]])
            let result = await failure(Array(repeating: .reply(200, broken), count: 4))
            #expect(result.error == expected)
            #expect(result.calls == calls)
        }
    }

    @Test func givesEachRequestItsOwnRetries() async throws {
        let busy = FakeTransport.Step.reply(529, apiError("overloaded_error", "Overloaded"))
        let pause = FakeTransport.Step.reply(200, message("pause_turn")), miss = FakeTransport.Step.reply(200, message("schema_enforcement_failed"))
        for steps in [[busy, busy, pause, busy, busy], [busy, pause, busy, pause, busy], [busy, busy, miss, busy, busy, miss, busy, busy]] {
            let transport = FakeTransport(steps + [.reply(200, goodReply)])
            let reply = try await makeClient(transport).answer(question)
            #expect(String(decoding: reply.json, as: UTF8.self) == #"{"kcal":250}"#)
        }
    }

    @Test func joinsAStreamByTheBook() async throws {
        // Event shapes from https://platform.claude.com/docs/en/build-with-claude/streaming, with an event type we don't know.
        let paused = """
        event: message_start\r
        data: {"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","content":[],"stop_reason":null,"usage":{"input_tokens":2679,"cache_read_input_tokens":21,"output_tokens":3}}}\r
        \r
        event: content_block_start\r
        data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}\r
        \r
        event: ping\r
        data: {"type": "ping"}\r
        \r
        event: content_block_delta\r
        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"The caf\u{e9}"}}\r
        \r
        event: content_block_delta\r
        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":" says\\n250"}}\r
        \r
        event: content_block_delta\r
        data: {"type":"content_block_delta","index":0,"delta":{"type":"citations_delta","citation":{"type":"web_search_result_location","url":"https://example.com"}}}\r
        \r
        event: content_block_stop\r
        data: {"type":"content_block_stop","index":0}\r
        \r
        event: something_new\r
        data: {"type":"something_new","index":0}\r
        \r
        event: content_block_start\r
        data: {"type":"content_block_start","index":1,"content_block":{"type":"server_tool_use","id":"srvtoolu_1","name":"web_search","input":{}}}\r
        \r
        event: content_block_delta\r
        data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":""}}\r
        \r
        event: content_block_delta\r
        data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\\"query"}}\r
        \r
        event: content_block_delta\r
        data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\\":\\"cafe\\"}"}}\r
        \r
        event: content_block_stop\r
        data: {"type":"content_block_stop","index":1 }\r
        \r
        event: message_delta\r
        data: {"type":"message_delta","delta":{"stop_reason":"pause_turn","stop_sequence":null},"usage":{"input_tokens":null,"output_tokens":510,"server_tool_use":{"web_search_requests":1}}}\r
        \r
        event: message_stop\r
        data: {"type":"message_stop"}\r
        \r

        """
        let transport = FakeTransport([.reply(200, paused), .reply(200, goodReply)])
        let reply = try await makeClient(transport).answer(question)
        #expect(reply.inputTokens == 2710) // 2679 + 21, then 10
        #expect(reply.outputTokens == 515)
        #expect(reply.webSearches == 1)
        let messages = try #require(try await bodies(transport)[1]["messages"] as? [[String: Any]])
        let expected = #"[{"type":"text","text":"The café says\n250","citations":[{"type":"web_search_result_location","url":"https://example.com"}]},{"type":"server_tool_use","id":"srvtoolu_1","name":"web_search","input":{"query":"cafe"}}]"#
        #expect(messages[1]["content"] as? NSArray == (try JSONSerialization.jsonObject(with: Data(expected.utf8)) as? NSArray))
    }

    @Test func countsEveryAttemptWhenAFallbackAnswers() async throws {
        let usage = #"{"input_tokens":100,"output_tokens":20,"iterations":[{"type":"message","input_tokens":100,"output_tokens":900},{"type":"fallback_message","input_tokens":60,"cache_read_input_tokens":40,"output_tokens":20}]}"#
        let reply = try await makeClient(FakeTransport([.reply(200, message("end_turn", content: #"[{"type":"text","text":"{}"}]"#, usage: usage))])).answer(question)
        #expect(reply.inputTokens == 200)
        #expect(reply.outputTokens == 920)
    }

    @Test func leavesOutWhatTheApiRefusesAfterAFallback() async throws {
        let content = #"""
        [{"type":"thinking","thinking":"","signature":"s1"},{"type":"text","text":"Looking."},
        {"type":"server_tool_use","id":"a","name":"web_search","input":{}},{"type":"web_search_tool_result","tool_use_id":"a","content":[]},
        {"type":"server_tool_use","id":"b","name":"web_search","input":{}},{"type":"fallback","from":{"model":"m1"},"to":{"model":"m2"}},
        {"type":"thinking","thinking":"","signature":"s2"},{"type":"server_tool_use","id":"c","name":"web_search","input":{}}]
        """#
        let transport = FakeTransport([.reply(200, message("pause_turn", content: content)), .reply(200, goodReply)])
        _ = try await makeClient(transport).answer(question)
        let messages = try #require(try await bodies(transport)[1]["messages"] as? [[String: Any]])
        let sent = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(sent.map { $0["type"] as? String }
            == ["text", "server_tool_use", "web_search_tool_result", "fallback", "thinking", "server_tool_use"])
        #expect(sent.compactMap { $0["id"] as? String } == ["a", "c"])
    }

    @Test func followsTheServersRetryAdvice() async {
        let noRetry = await failure([.reply(500, apiError("api_error", "Oops"), ["x-should-retry": "false"]), .reply(200, goodReply)])
        #expect(noRetry.calls == 1)
        let yesRetry = await failure([.reply(400, apiError("invalid_request_error", "Oops"), ["x-should-retry": "true"]), .reply(403, "")])
        #expect(yesRetry.error == .server(status: 403, message: "HTTP 403"))
        #expect(yesRetry.calls == 2)
        let longWait = await failure([.reply(429, apiError("rate_limit_error", "slow down"), ["retry-after": "600"]), .reply(200, goodReply)])
        #expect(longWait.error == .rateLimited(retryAfter: 600))
        #expect(longWait.calls == 1)
    }

    @Test func neverShowsTheKey() async {
        let client = makeClient(FakeTransport([]))
        var dumped = ""
        dump(client, to: &dumped)
        #expect(!dumped.contains(testKey))
        #expect(!"\(client)".contains(testKey))
        #expect(!String(reflecting: client).contains(testKey))

        let echoed = await failure([.reply(400, apiError("invalid_request_error", "bad header \(testKey)"))])
        #expect(echoed.error == .server(status: 400, message: "bad header [key]"))
        let leaky = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "failed with \(testKey)"])
        #expect(await failure([.fail(leaky)]).error == .network("failed with [key]"))
    }

    @Test func reportsNetworkErrorsAndCancellation() async {
        let offline = await failure([.fail(URLError(.notConnectedToInternet)), .reply(200, goodReply)])
        guard case .network = offline.error else { Issue.record("Got \(String(describing: offline.error))"); return }
        #expect(offline.calls == 1)
        await #expect(throws: CancellationError.self) { try await makeClient(FakeTransport([.fail(URLError(.cancelled))])).answer(question) }
    }

    @Test func needsAKeyBeforeItSendsAnything() async {
        let transport = FakeTransport([.reply(200, goodReply)])
        await #expect(throws: ModelError.missingKey) { try await makeClient(transport, key: " \n").answer(question) }
        await #expect(throws: ModelError.missingKey) { try await makeClient(transport, key: "").checkKey() }
        #expect(await transport.requests.isEmpty)
    }

    @Test func checksTheKeyWithTheModelsApi() async throws {
        let transport = FakeTransport([
            .reply(200, #"{"type":"model","id":"claude-opus-5-6","display_name":"Claude Opus 5.6"}"#),
            .reply(401, apiError("authentication_error", "invalid x-api-key")),
            .reply(403, apiError("permission_error", "Not in your region.")),
        ])
        let client = makeClient(transport, key: " \(testKey)\n")
        try await client.checkKey()
        await #expect(throws: ModelError.badKey) { try await client.checkKey() }
        await #expect(throws: ModelError.server(status: 403, message: "Not in your region.")) { try await client.checkKey() }
        let request = try #require(await transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/models/claude-opus-5-6")
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
        #expect(request.value(forHTTPHeaderField: "x-api-key") == testKey)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
    }
}

// MARK: Real sockets

/// Answers each connection on this machine with the next of `replies`, sent as is, then hangs up.
private final class LocalServer: @unchecked Sendable {
    let port: UInt16
    private let lock = NSLock()
    private var count = 0
    var requests: Int { lock.withLock { count } }

    init(_ replies: [String]) throws {
        #if canImport(Glibc)
        let listener = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isOpen = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, size) == 0 && listen(listener, 8) == 0 && getsockname(listener, $0, &size) == 0
            }
        }
        try #require(isOpen)
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in
            for reply in replies {
                let connection = accept(listener, nil, nil)
                LocalServer.readRequest(connection)
                lock.withLock { count += 1 }
                _ = Array(reply.utf8).withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
                close(connection)
            }
            close(listener)
        }
    }

    private static func readRequest(_ connection: Int32) {
        var text = "", buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(connection, &buffer, buffer.count)
            guard count > 0 else { return }
            text += String(decoding: buffer[..<count], as: UTF8.self)
            let parts = text.components(separatedBy: "\r\n\r\n")
            let length = parts[0].lowercased().components(separatedBy: "content-length: ").last.flatMap { Int($0.prefix { $0.isNumber }) } ?? 0
            if parts.count > 1, parts[1].utf8.count >= length { return }
        }
    }
}

/// The app's own transport, pointed at a local server.
private struct Rerouted: HttpTransport {
    let port: UInt16

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.url = URL(string: "http://127.0.0.1:\(port)/")
        return try await URLSessionTransport().send(request)
    }
}

@Suite struct URLSessionTransportTests {
    @Test func neverTakesTheKeyThroughARedirect() async throws {
        let stolen = try LocalServer([httpReply(goodReply)])
        let server = try LocalServer(["HTTP/1.1 307 Moved\r\nLocation: http://localhost:\(stolen.port)/\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"])
        let client = AnthropicClient(apiKey: testKey, transport: Rerouted(port: server.port))
        await #expect(throws: ModelError.server(status: 307, message: "HTTP 307")) { try await client.answer(question) }
        #expect(server.requests == 1)
        #expect(stolen.requests == 0)
    }

    @Test func followsARedirectWithoutAKey() async throws {
        let target = try LocalServer([httpReply("found")])
        let server = try LocalServer(["HTTP/1.1 302 Found\r\nLocation: http://localhost:\(target.port)/\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"])
        let (data, _) = try await URLSessionTransport().send(URLRequest(url: URL(string: "http://127.0.0.1:\(server.port)/")!))
        #expect(String(decoding: data, as: UTF8.self) == "found")
    }

    @Test func asksAgainWhenTheLineDrops() async throws {
        let server = try LocalServer(["", String(httpReply(goodReply).dropLast(100)), httpReply(goodReply)])
        let reply = try await AnthropicClient(apiKey: testKey, transport: Rerouted(port: server.port), sleep: { _ in }).answer(question)
        #expect(String(decoding: reply.json, as: UTF8.self) == #"{"kcal":250}"#)
        #expect(server.requests == 3)
    }
}

private func httpReply(_ body: String) -> String {
    "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
}
