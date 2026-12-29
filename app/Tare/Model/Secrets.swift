import CalorieCore
import Foundation
import Security

/// The app's addresses, from Config/App.xcconfig.
nonisolated enum AppConfig {
    static let accounts = url("AccountsUrl") ?? URL(string: "https://accounts.transbay.dev")!
    /// Nil until you set RELAY_URL. The user can also type one in.
    static let relay = url("RelayUrl")

    private static func url(_ key: String) -> URL? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }
}

/// Keys and tokens, in the Keychain of this phone only. They never go into backups or files.
nonisolated struct Secrets: Sendable {
    /// Sample data uses its own drawer, so tests never touch real keys.
    var service = "dev.transbay.tare"

    var apiKey: String? {
        get { text("apiKey") }
        nonmutating set { set(newValue, "apiKey") }
    }
    var ownServer: String? {
        get { text("ownServer") }
        nonmutating set { set(newValue, "ownServer") }
    }
    var ownServerKey: String? {
        get { text("ownServerKey") }
        nonmutating set { set(newValue, "ownServerKey") }
    }
    var routine: RoutineClient.Routine? {
        get { value("routine") }
        nonmutating set { setValue(newValue, "routine") }
    }
    /// The relay the user typed in, or the one the app was built with.
    var relay: URL? {
        get { text("relay").flatMap(URL.init(string:)) ?? AppConfig.relay }
        nonmutating set { set(newValue?.absoluteString, "relay") }
    }
    var session: AccountSession? {
        get { value("session") }
        nonmutating set { setValue(newValue, "session") }
    }

    func deleteAll() {
        for name in ["apiKey", "ownServer", "ownServerKey", "routine", "relay", "session"] { set(nil, name) }
    }

    private func value<Value: Decodable>(_ name: String) -> Value? { data(name).flatMap { try? JSONDecoder().decode(Value.self, from: $0) } }
    private func setValue<Value: Encodable>(_ value: Value?, _ name: String) { write(value.flatMap { try? JSONEncoder().encode($0) }, name) }
    private func text(_ name: String) -> String? { data(name).flatMap { String(data: $0, encoding: .utf8) } }

    private func set(_ text: String?, _ name: String) {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        write(trimmed?.isEmpty == false ? trimmed.map { Data($0.utf8) } : nil, name)
    }

    private func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name]
    }

    private func data(_ name: String) -> Data? {
        var found: CFTypeRef?
        let query = query(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        return SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    private func write(_ data: Data?, _ name: String) {
        let place = query(name)
        guard let data else {
            SecItemDelete(place as CFDictionary)
            return
        }
        // Readable after the first unlock, so that a meal can be counted in the background.
        let item: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        // Changed in place, so that the old one is not lost when the new one can't be saved.
        if SecItemUpdate(place as CFDictionary, item as CFDictionary) == errSecItemNotFound {
            SecItemAdd(place.merging(item) { $1 } as CFDictionary, nil)
        }
    }
}
