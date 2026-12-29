import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A sign-in to Transbay Accounts. Belongs in the Keychain.
public struct AccountSession: Codable, Equatable, Sendable {
    public var username: String
    public var accessToken: String
    public var refreshToken: String

    /// Stays the same when the user changes their name.
    public var accountId: String? { SignIn.claims(of: accessToken)?.sub }
}

/// Signs people in through the system browser. The answer comes back to `dev.transbay.tare://auth`.
public struct TransbayAccounts: Sendable {
    public enum Provider: String, CaseIterable, Sendable { case apple, google }
    public enum Redeemed: Equatable, Sendable { case signedIn(AccountSession), needsUsername }
    public enum Failure: Error, Equatable, Sendable {
        /// The user closed the browser.
        case cancelled
        case signedOut
        /// Text for the user.
        case refused(String)
    }

    public static let scheme = "dev.transbay.tare"

    public var address: URL
    public var transport: any HttpTransport

    public init(address: URL, transport: any HttpTransport = URLSessionTransport()) {
        self.address = address
        self.transport = transport
    }

    /// `challenge` is the SHA-256 of the verifier in base64url. `state` comes back unchanged.
    public func startUrl(_ provider: Provider, challenge: String, state: String) -> URL {
        var parts = URLComponents(url: address.appendingPathComponent("auth/\(provider.rawValue)/start"), resolvingAgainstBaseURL: false)!
        parts.queryItems = [.init(name: "app", value: "tare"), .init(name: "challenge", value: challenge), .init(name: "app_state", value: state)]
        return parts.url!
    }

    /// The one-time code in the address that the browser came back to.
    public static func code(in callback: URL, state: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard callback.scheme == scheme, value("state") == state else { throw Failure.refused("That sign-in did not start here. Try again.") }
        if value("error") == "cancelled" { throw Failure.cancelled }
        guard let code = value("code"), !code.isEmpty else { throw Failure.refused("That sign-in did not work. Try again.") }
        return code
    }

    /// Trades the code for a session. A new account needs a username: ask for one and call again with the same code, within three minutes.
    public func redeem(code: String, verifier: String, username: String? = nil) async throws -> Redeemed {
        var body = ["code": code, "verifier": verifier]
        body["username"] = username
        let data = try await post("auth/app/redeem", body)
        struct NeedsUsername: Decodable { var needsUsername: Bool? }
        if try JSONDecoder().decode(NeedsUsername.self, from: data).needsUsername == true { return .needsUsername }
        return .signedIn(try session(from: data))
    }

    /// Each refresh token works once. Never call this twice at the same time: `SignIn` sees to that.
    public func refresh(_ session: AccountSession) async throws -> AccountSession {
        try self.session(from: await post("session/refresh", ["refreshToken": session.refreshToken]))
    }

    public func signOut(_ session: AccountSession) async { _ = try? await post("session/signout", ["refreshToken": session.refreshToken]) }

    private func session(from data: Data) throws -> AccountSession {
        struct Reply: Decodable {
            struct Account: Decodable { var username: String }
            var account: Account
            var accessToken, refreshToken: String
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        return AccountSession(username: reply.account.username, accessToken: reply.accessToken, refreshToken: reply.refreshToken)
    }

    private func post(_ path: String, _ body: [String: String]) async throws -> Data {
        var request = URLRequest(url: address.appendingPathComponent(path), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await send(request)
    }

    func send(_ request: URLRequest) async throws -> Data {
        let (data, response): (Data, HTTPURLResponse)
        do { (data, response) = try await transport.send(request) } catch let error as URLError { throw ModelError.network(error.localizedDescription) }
        switch response.statusCode {
        case 200...299: return data
        case 401: throw Failure.signedOut
        case 429, 500...: throw ModelError.overloaded
        default:
            struct Reply: Decodable { var error: String }
            throw Failure.refused((try? JSONDecoder().decode(Reply.self, from: data))?.error ?? "That did not work. Try again.")
        }
    }
}

/// Holds the session and keeps its access token fresh.
public actor SignIn {
    private let accounts: TransbayAccounts
    private let now: @Sendable () -> Date
    /// Called with each new session, and with nil once signed out. Save it before anything else happens.
    private let save: @Sendable (AccountSession?) -> Void
    private var session: AccountSession?
    private var refreshing: Task<AccountSession, any Error>?

    public init(
        accounts: TransbayAccounts, session: AccountSession?, now: @escaping @Sendable () -> Date = { Date() },
        save: @escaping @Sendable (AccountSession?) -> Void
    ) {
        self.accounts = accounts
        self.session = session
        self.now = now
        self.save = save
    }

    public var username: String? { session?.username }

    public func set(_ session: AccountSession) {
        self.session = session
        save(session)
    }

    public func signOut() async {
        guard let session else { return }
        self.session = nil
        save(nil)
        await accounts.signOut(session)
    }

    /// A token good for at least a minute. Callers at the same time share one refresh.
    public func accessToken() async throws -> String {
        guard let session else { throw TransbayAccounts.Failure.signedOut }
        if let expiry = Self.expiry(of: session.accessToken), expiry.timeIntervalSince(now()) > 60 { return session.accessToken }
        if let refreshing { return try await refreshing.value.accessToken }
        let task = Task { try await accounts.refresh(session) }
        refreshing = task
        let answer = await task.result
        refreshing = nil
        // Signed out, or in again, while we waited.
        guard self.session == session else { return try await accessToken() }
        do {
            let fresh = try answer.get()
            set(fresh)
            return fresh.accessToken
        } catch TransbayAccounts.Failure.signedOut {
            self.session = nil
            save(nil)
            throw TransbayAccounts.Failure.signedOut
        }
    }

    struct Claims: Decodable {
        var exp: Double
        var sub: String?
    }

    static func expiry(of token: String) -> Date? { claims(of: token).map { Date(timeIntervalSince1970: $0.exp) } }

    /// Reads the token without checking its signature. The servers do that; the phone only wants to know what it holds.
    static func claims(of token: String) -> Claims? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var text = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        return Data(base64Encoded: text).flatMap { try? JSONDecoder().decode(Claims.self, from: $0) }
    }
}
