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

private func message(_ stopReason: String, content: String = "[]", usage: String = #"{"input_tokens":10,"output_tokens":5}"#, extra: String = "") -> String {
    #"{"id":"msg_1","type":"message","role":"assistant","model":"claude-opus-5-6","content":\#(content),"stop_reason":"\#(stopReason)","stop_sequence":null,"usage":\#(usage)\#(extra)}"#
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
        #expect(request.timeoutInterval == 300)
        #expect(request.value(forHTTPHeaderField: "x-api-key") == testKey)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01")
        #expect(request.value(forHTTPHeaderField: "content-type") == "application/json")

        let body = try await bodies(transport)[0]
        #expect(body["model"] as? String == "claude-opus-5-6")
        #expect(body["max_tokens"] as? Int == 16000)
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
            .reply(200, message("pause_turn", content: firstPause, usage: #"{"input_tokens":100,"output_tokens":20,"server_tool_use":{"web_search_requests":2}}"#, extra: #","container":{"id":"container_1","expires_at":"2026-12-29T12:00:00Z"}"#)),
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
        #expect(await failure([.reply(200, "<html>")]).error == .badAnswer("The reply was not JSON."))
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
            (403, apiError("permission_error", "not allowed"), .badKey),
            (400, apiError("invalid_request_error", "max_tokens: Field required"), .server(status: 400, message: "max_tokens: Field required")),
            (404, "not json", .server(status: 404, message: "HTTP 404")),
            (429, apiError("rate_limit_error", "spend cap", details: #","details":{"error_code":"enforced_spend_limit_reached"}"#), .rateLimited(retryAfter: nil)),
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

    @Test func recoversAfterOneBusyReply() async throws {
        let transport = FakeTransport([.reply(529, apiError("overloaded_error", "Overloaded")), .reply(200, goodReply)])
        let reply = try await makeClient(transport).answer(question)
        #expect(String(decoding: reply.json, as: UTF8.self) == #"{"kcal":250}"#)
    }

    @Test func followsTheServersRetryAdvice() async {
        let noRetry = await failure([.reply(500, apiError("api_error", "Oops"), ["x-should-retry": "false"]), .reply(200, goodReply)])
        #expect(noRetry.calls == 1)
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
        ])
        let client = makeClient(transport, key: " \(testKey)\n")
        try await client.checkKey()
        await #expect(throws: ModelError.badKey) { try await client.checkKey() }
        let request = try #require(await transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/models/claude-opus-5-6")
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
        #expect(request.value(forHTTPHeaderField: "x-api-key") == testKey)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
    }
}
