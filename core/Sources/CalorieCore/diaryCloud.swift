import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Reads and writes the copy of the diary in the user's Transbay account.
public struct DiaryCloud: Sendable {
    public var accounts: TransbayAccounts
    /// The only account that this reads and writes, whoever is signed in by then.
    public var accountId: String?
    public var accessToken: @Sendable () async throws -> String

    public init(accounts: TransbayAccounts, accountId: String?, accessToken: @escaping @Sendable () async throws -> String) {
        self.accounts = accounts
        self.accountId = accountId
        self.accessToken = accessToken
    }

    /// Everything that changed in the account after the cursor.
    public func pull(since cursor: Int) async throws -> (changes: [DiarySync.Change], cursor: Int) {
        var (changes, cursor) = ([DiarySync.Change](), cursor)
        while true {
            let reply = try await ask("GET", query: [URLQueryItem(name: "since", value: String(cursor))])
            guard let page = try? JSONSerialization.jsonObject(with: reply) as? [String: Any], let items = page["items"] as? [[String: Any]],
                  let next = (page["cursor"] as? NSNumber)?.intValue
            else { throw ModelError.badAnswer("The account gave no list.") }
            changes += items.compactMap(Self.change)
            guard page["more"] as? Bool == true, next > cursor else { return (changes, next) }
            cursor = next
        }
    }

    public func push(_ changes: [DiarySync.Change]) async throws {
        let list = changes.filter { ($0.json?.count ?? 0) <= DiarySync.mostBytes }.map { change -> [String: Any] in
            var item: [String: Any] = ["collection": change.id.collection, "key": change.id.key, "updatedAt": change.date.formatted(Self.time)]
            if let entry = change.json.flatMap({ try? JSONSerialization.jsonObject(with: Self.withoutZeros($0)) }) { item["doc"] = entry } else {
                (item["deleted"], item["byUser"]) = (true, true)
            }
            return item
        }
        guard !list.isEmpty else { return }
        _ = try await ask("POST", body: JSONSerialization.data(withJSONObject: ["changes": list]))
    }

    /// Deletes the whole copy. Other phones on the same account keep their diaries and stop saving.
    public func deleteAll(now: Date = Date()) async throws {
        var (held, cursor) = try await pull(since: 0)
        // Later than all that is there, also when this phone's clock is behind.
        let date = held.map { $0.date.addingTimeInterval(DiarySync.tick) }.reduce(now, max)
        // First, so that no other phone sees the deletes without it.
        try await push([.init(id: DiarySync.erased, json: Data("{}".utf8), date: date)])
        // Until nothing comes in any more: another phone may be saving at the same time.
        repeat {
            let live = held.filter(Self.isLive).map { DiarySync.Change(id: $0.id, json: nil, date: max(date, $0.date.addingTimeInterval(DiarySync.tick))) }
            for start in stride(from: 0, to: live.count, by: 200) { try await push(Array(live[start..<min(start + 200, live.count)])) }
            (held, cursor) = try await pull(since: cursor)
        } while held.contains(where: Self.isLive)
    }

    private static func isLive(_ change: DiarySync.Change) -> Bool { change.json != nil && change.id != DiarySync.erased }

    /// An AI can write a zero character in a name. The account's database can't hold one, and would refuse the whole push each time.
    private static func withoutZeros(_ json: Data) -> Data {
        let text = String(decoding: json, as: UTF8.self)
        guard text.contains(#"\u0000"#) else { return json }
        return Data(text.replacingOccurrences(of: #"(?<!\\)((?:\\\\)*)\\u0000"#, with: "$1", options: .regularExpression).utf8)
    }

    private static let time = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private static func change(_ item: [String: Any]) -> DiarySync.Change? {
        guard let collection = item["collection"] as? String, let key = item["key"] as? String, let text = item["updatedAt"] as? String,
              let date = (try? Date(text, strategy: time)) ?? (try? Date(text, strategy: .iso8601))
        else { return nil }
        let entry = item["deleted"] as? Bool == true ? nil : item["doc"].flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        return DiarySync.Change(id: .init(collection: collection, key: key), json: entry, date: date)
    }

    private func ask(_ method: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: accounts.address.appendingPathComponent("me/data/tare").appending(queryItems: query), timeoutInterval: 60)
        request.httpMethod = method
        let token = try await accessToken()
        guard SignIn.claims(of: token)?.sub == accountId else { throw TransbayAccounts.Failure.signedOut }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await accounts.send(request)
    }
}
