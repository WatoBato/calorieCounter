import Foundation
import Testing
@testable import CalorieCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let address = URL(string: "https://accounts.example.com")!
private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func token(expiresIn seconds: Double) -> String {
    let claims = Data(#"{"exp":\#(Int(start.timeIntervalSince1970 + seconds)),"sub":"a"}"#.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    return "e30.\(claims).c2ln"
}

private actor Server: HttpTransport {
    let status: Int, delay: UInt64
    private(set) var bodies: [String] = []
    init(status: Int = 200, delayMs: UInt64 = 20) { (self.status, delay) = (status, delayMs * 1_000_000) }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        bodies.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self))
        let count = bodies.count
        try await Task.sleep(nanoseconds: delay)
        let body = status == 200 ? #"{"account":{"username":"ann"},"accessToken":"\#(token(expiresIn: 900))","refreshToken":"r\#(count)"}"# : #"{"error":"No."}"#
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private final class Saved: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [AccountSession?] = []
    func add(_ value: AccountSession?) { lock.withLock { values.append(value) } }
    var all: [AccountSession?] { lock.withLock { values } }
}

private func signIn(_ server: Server, expiresIn: Double, _ saved: Saved = Saved()) -> SignIn {
    let session = AccountSession(username: "ann", accessToken: token(expiresIn: expiresIn), refreshToken: "r0")
    return SignIn(accounts: TransbayAccounts(address: address, transport: server), session: session, now: { start }) { saved.add($0) }
}

@Test func aFreshTokenIsUsedAsItIs() async throws {
    let server = Server()
    #expect(try await signIn(server, expiresIn: 600).accessToken() == token(expiresIn: 600))
    #expect(await server.bodies.isEmpty)
}

@Test func manyCallersShareOneRefresh() async throws {
    let server = Server(), saved = Saved()
    let signIn = signIn(server, expiresIn: 10, saved)
    try await withThrowingTaskGroup(of: String.self) { group in
        for _ in 0..<8 { group.addTask { try await signIn.accessToken() } }
        for try await fresh in group { #expect(fresh == token(expiresIn: 900)) }
    }
    #expect(await server.bodies == [#"{"refreshToken":"r0"}"#])
    #expect(saved.all.map { $0?.refreshToken } == ["r1"])
}

@Test func aRefusedRefreshSignsOutButATroubledServerDoesNot() async {
    let saved = Saved(), ended = signIn(Server(status: 401), expiresIn: 10, saved)
    await #expect(throws: TransbayAccounts.Failure.signedOut) { try await ended.accessToken() }
    #expect(await ended.username == nil && saved.all == [nil])
    let kept = signIn(Server(status: 503), expiresIn: 10)
    await #expect(throws: ModelError.overloaded) { try await kept.accessToken() }
    #expect(await kept.username == "ann")
}

@Test func aSignInDuringARefreshWins() async throws {
    let server = Server(delayMs: 500), saved = Saved(), signIn = signIn(server, expiresIn: 10, saved)
    let old = Task { try await signIn.accessToken() }
    while await server.bodies.isEmpty { await Task.yield() }
    let new = AccountSession(username: "bo", accessToken: token(expiresIn: 800), refreshToken: "b0")
    await signIn.set(new)
    #expect(try await old.value == new.accessToken)
    #expect(await signIn.username == "bo" && saved.all == [new])
}

@Test func onlyOurOwnCallbackIsAccepted() throws {
    func code(_ text: String) throws -> String { try TransbayAccounts.code(in: URL(string: text)!, state: "s1") }
    #expect(try code("dev.transbay.tare://auth?code=abc&state=s1") == "abc")
    #expect(throws: TransbayAccounts.Failure.cancelled) { try code("dev.transbay.tare://auth?error=cancelled&state=s1") }
    for bad in ["dev.transbay.tare://auth?code=abc&state=s2", "other://auth?code=abc&state=s1", "dev.transbay.tare://auth?state=s1"] {
        #expect(throws: (any Error).self) { try code(bad) }
    }
    let url = TransbayAccounts(address: address).startUrl(.apple, challenge: "c", state: "s1").absoluteString
    #expect(url == "https://accounts.example.com/auth/apple/start?app=tare&challenge=c&app_state=s1")
}
