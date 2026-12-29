import Foundation
import Testing
@testable import CalorieCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private actor FakeWeb: HttpTransport {
    typealias Answer = (status: Int, body: String, headers: [String: String])
    private var answers: [String: Answer]
    private(set) var asked: [URLRequest] = []

    init(_ answers: [String: Answer]) { self.answers = answers }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        asked.append(request)
        let key = "\(request.httpMethod ?? "GET") \(request.url!.path)"
        let answer = answers[key] ?? (404, "{}", [:])
        return (Data(answer.body.utf8), HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)!)
    }

    func paths() -> [String] { asked.map { "\($0.httpMethod ?? "GET") \($0.url!.host!)\($0.url!.path)" } }
    func body(_ index: Int) -> String { String(decoding: asked[index].httpBody ?? Data(), as: UTF8.self) }
    func header(_ name: String, _ index: Int) -> String? { asked[index].value(forHTTPHeaderField: name) }
}

private let fire = "POST /v1/claude_code/routines/trig_1/fire"
private let made: FakeWeb.Answer = (201, #"{"id":"m1","ticket":"t1","expiresAt":"2027-01-01T00:00:00Z"}"#, [:])
private let request = MealRequest(photos: [MealPhoto(data: Data([1, 2, 3]), mediaType: .jpeg)], note: "from Delica")

private func client(_ web: FakeWeb) -> RoutineClient {
    RoutineClient(routine: .init(id: "trig_1", token: "secretToken"), relay: URL(string: "https://relay.example.com")!, transport: web) { "signIn" }
}

private func estimate(_ query: String, kcal: Double, protein: Double = 0, carbs: Double = 0, fat: Double = 0) -> String {
    """
    {"scale":"s","title":"Lunch","kind":"food","items":[{"name":"Food","reason":"r","grams":200,"gramsLow":150,"gramsHigh":260,"isHidden":false,"usdaQuery":"\(query)",
    "per100":{"kcal":\(kcal),"protein":\(protein),"carbs":\(carbs),"fat":\(fat),"fiber":0,"sugar":0,"saturatedFat":0,"sodium":0},
    "publishedKcal":null,"publishedProtein":null,"publishedCarbs":null,"publishedFat":null,"publishedUrl":null}],"plantShare":0.5,"confidence":0.7,"question":null}
    """
}

@Test func theTokenGoesOnlyToClaudeAndTheSignInOnlyToTheRelay() async throws {
    let web = FakeWeb(["POST /meals": made, fire: (200, "{}", [:])])
    #expect(try await client(web).start(request) == "m1")
    #expect(await web.paths() == ["POST relay.example.com/meals", "POST api.anthropic.com/v1/claude_code/routines/trig_1/fire"])
    #expect(await web.header("Authorization", 0) == "Bearer signIn")
    #expect(await web.header("Authorization", 1) == "Bearer secretToken")
    #expect(await !web.body(0).contains("secretToken"))
    #expect(await web.body(1) == #"{"text":"meal m1 ticket t1"}"#)
    let upload = await web.body(0)
    #expect(upload.contains(#""data":"AQID""#) && upload.contains("from Delica"))
}

@Test func aLimitSaysWhenToTryAgainAndLeavesNothingBehind() async throws {
    let web = FakeWeb(["POST /meals": made, fire: (429, "{}", ["Retry-After": "1800"]), "DELETE /meals/m1": (204, "", [:])])
    await #expect(throws: ModelError.rateLimited(retryAfter: 1800)) { try await client(web).start(request) }
    #expect(await web.paths().last == "DELETE relay.example.com/meals/m1")
}

@Test func aWrongRoutineTokenIsTheUsersToFix() async throws {
    let web = FakeWeb(["POST /meals": made, fire: (401, "{}", [:])])
    await #expect(throws: ModelError.badKey) { try await client(web).start(request) }
}

@Test func waitingThenDone() async throws {
    let waiting = FakeWeb(["GET /meals/m1": (200, #"{"state":"waiting"}"#, [:])])
    #expect(try await client(waiting).collect("m1", request: request) == nil)
    let answer = #"{"state":"done","answer":{"research":null,"sizes":null,"estimate":\#(estimate("rice white long-grain cooked", kcal: 130, protein: 2.7, carbs: 28, fat: 0.3))}}"#
    let done = FakeWeb(["GET /meals/m1": (200, answer, [:])])
    let meal = try #require(try await client(done).collect("m1", request: request))
    guard case .usda(_, let name) = meal.items[0].source else { Issue.record("no USDA row"); return }
    #expect(name.lowercased().contains("rice"))
    #expect((230...290).contains(meal.total.kcal))  // 200 g of cooked rice, about 1.3 kcal/g
    let gone = FakeWeb([:])
    await #expect(throws: ModelError.badAnswer("The relay no longer has this meal.")) { try await client(gone).collect("m1", request: request) }
}

@Test(arguments: [("olives kalamata", 230.0, 1.5, 4.0, 23.0), ("zzqqxx", 100.0, 5.0, 10.0, 4.0)])
func aRowThatIsNotTheFoodIsNotUsed(query: String, kcal: Double, protein: Double, carbs: Double, fat: Double) async throws {
    let answer = #"{"state":"done","answer":{"research":null,"sizes":null,"estimate":\#(estimate(query, kcal: kcal, protein: protein, carbs: carbs, fat: fat))}}"#
    let meal = try #require(try await client(FakeWeb(["GET /meals/m1": (200, answer, [:])])).collect("m1", request: request))
    if case .usda(_, let name) = meal.items[0].source { #expect(name.lowercased().hasPrefix("olives")) }
}

@Test func routineSchemaIsValidJsonAndSmallEnough() throws {
    let schema = try #require(try JSONSerialization.jsonObject(with: Data(Prompts.routineSchema.utf8)) as? [String: Any])
    #expect((schema["required"] as? [String]) == ["research", "sizes", "estimate"])
    #expect(Prompts.routine.utf8.count + Prompts.routineSchema.utf8.count < 40_000)  // the relay takes 64 KB
    #expect(RoutineClient.setupPrompt(relay: URL(string: "https://relay.example.com/")!).contains("https://relay.example.com/work/<id>"))
}
