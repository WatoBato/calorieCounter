import Foundation

/// Keeps a diary in a folder: one file a month, one for everything else, and the photos.
/// A month's file is small, so logging a meal stays quick after years of use.
public struct DiaryStore: Sendable {
    public let folder: URL

    public init(folder: URL) throws {
        self.folder = folder
        for name in ["days", "photos"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    private var aboutFile: URL { folder.appendingPathComponent("about.json") }
    private var syncFile: URL { folder.appendingPathComponent("sync.json") }
    private var queueFile: URL { folder.appendingPathComponent("queue.json") }
    private func monthFile(_ month: String) -> URL { folder.appendingPathComponent("days/\(month).json") }

    private struct SavedDay: Codable {
        var day: Day
        var record: DayRecord
    }

    /// The month a day belongs to, such as "2026-12".
    static func month(of day: Day) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(day.number) * 86_400))
        return String(format: "%04d-%02d", parts.year!, parts.month!)
    }

    /// Throws when a file exists and can't be read, so that a later save can't wipe it.
    public func load() throws -> Diary {
        var about = Diary.About()
        if FileManager.default.fileExists(atPath: aboutFile.path) { about = try JSONDecoder().decode(Diary.About.self, from: Data(contentsOf: aboutFile)) }
        var days: [Day: DayRecord] = [:]
        let files = try FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent("days"), includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "json" {
            for saved in try JSONDecoder().decode([SavedDay].self, from: Data(contentsOf: file)) { days[saved.day] = saved.record }
        }
        return Diary(days: days, about: about)
    }

    /// Writes only the files that differ between `old` and `new`.
    public func save(_ new: Diary, replacing old: Diary) throws {
        if new.about != old.about { try write(new.about, to: aboutFile) }
        let changed = Set(new.days.keys).union(old.days.keys).filter { new.days[$0] != old.days[$0] }
        guard !changed.isEmpty else { return }
        let byMonth = Dictionary(grouping: new.days.keys, by: Self.month)
        for month in Set(changed.map(Self.month)) {
            try write((byMonth[month] ?? []).sorted().map { SavedDay(day: $0, record: new[$0]) }, to: monthFile(month))
        }
    }

    /// Throws when the file exists and can't be read, like `load`.
    public func loadQueue() throws -> MealQueue {
        guard FileManager.default.fileExists(atPath: queueFile.path) else { return MealQueue() }
        return try JSONDecoder().decode(MealQueue.self, from: Data(contentsOf: queueFile))
    }

    public func save(_ queue: MealQueue) throws { try write(queue, to: queueFile) }

    /// Nil when there is none, or it can't be read.
    public func loadSync(for diary: Diary) -> DiarySync? {
        guard var sync = (try? Data(contentsOf: syncFile)).flatMap({ try? JSONDecoder().decode(DiarySync.self, from: $0) }) else { return nil }
        if !sync.hasJoined { sync.rejoin(diary) }
        return sync
    }

    public func save(_ sync: DiarySync?) throws {
        guard let sync else { return try FileManager.default.removeItem(at: syncFile) }
        do { try write(sync, to: syncFile) } catch {
            // On a full phone the old file would forget this change. A small one in its place lets the phone and the account join afresh.
            try? FileManager.default.removeItem(at: syncFile)
            try write(DiarySync(joining: Diary(), accountId: sync.accountId), to: syncFile)
        }
    }

    /// Returns the photo's file name.
    public func savePhoto(_ data: Data, name: String = UUID().uuidString + ".jpg") throws -> String {
        try write(data, to: photoFile(name))
        return name
    }

    public func photoFile(_ name: String) -> URL { folder.appendingPathComponent("photos").appendingPathComponent((name as NSString).lastPathComponent) }

    /// Deletes photos that nothing in the diary uses. A photo younger than a day may still be on its way in.
    /// `waiting` names the photos of meals in the queue, which can wait for days.
    public func removeUnusedPhotos(_ diary: Diary, waiting: [String] = [], now: Date = Date()) {
        let used = Set(waiting + diary.days.values.flatMap(\.meals).compactMap(\.photo) + diary.about.saved.compactMap(\.photo) + diary.about.bodyPhotos.map(\.photo))
        let files = (try? FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent("photos"), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where !used.contains(file.lastPathComponent) {
            let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(changed) > 86_400 { try? FileManager.default.removeItem(at: file) }
        }
    }

    public func deleteAll() throws {
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: file) }
        _ = try DiaryStore(folder: folder)
    }

    private func write(_ value: some Encodable, to file: URL) throws { try write(JSONEncoder().encode(value), to: file) }

    private func write(_ data: Data, to file: URL) throws {
        #if os(iOS)
        // Readable after the first unlock, so that a meal can be counted while the phone is locked.
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }
}
