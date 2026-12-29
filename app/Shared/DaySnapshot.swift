import CalorieCore
import Foundation

/// The few numbers that the widgets and the Live Activity show. The app writes it after each change.
nonisolated struct DaySnapshot: Codable, Hashable {
    nonisolated struct Part: Codable, Hashable {
        var eaten = 0.0
        var goal = 0.0
        var share: Double { goal > 0 ? eaten / goal : 0 }
    }

    var day = Day(number: 0)
    var calories = Part()
    var protein = Part()
    var carbs = Part()
    var fat = Part()
    var loggingStreak = 0
    var goalStreak = 0
    /// The days after this one as they will be if nothing more is logged. The last one stands for all that follow.
    var ahead: [DaySnapshot] = []

    var caloriesLeft: Double { calories.goal - calories.eaten }

    /// This day, or a later one when the day has turned and the app has not run.
    func on(_ day: Day) -> DaySnapshot { day > self.day ? ahead.first { $0.day == day } ?? ahead.last ?? self : self }
}

/// The folder that the app and its widgets share.
enum SharedFolder {
    static let url: URL = {
        let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String
        return group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) } ?? URL.documentsDirectory
    }()

    private static var snapshotFile: URL { url.appending(path: "snapshot.json") }

    static func readSnapshot() -> DaySnapshot? {
        (try? Data(contentsOf: snapshotFile)).flatMap { try? JSONDecoder().decode(DaySnapshot.self, from: $0) }
    }

    static func write(_ snapshot: DaySnapshot) {
        try? JSONEncoder().encode(snapshot).write(to: snapshotFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// Addresses that open one part of the app, for widgets: `<bundle id>://camera`.
enum DeepLink: String {
    case today, camera, barcode, search, water

    var url: URL { URL(string: "\(Self.scheme)://\(rawValue)")! }

    /// The app's own bundle id. A widget's id has one part more.
    private static var scheme: String {
        let id = Bundle.main.bundleIdentifier ?? "dev.transbay.tare"
        return id.hasSuffix(".widgets") ? String(id.dropLast(".widgets".count)) : id
    }

    init?(_ url: URL) { self.init(rawValue: url.host() ?? "") }
}
