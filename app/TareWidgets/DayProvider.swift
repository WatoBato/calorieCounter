import CalorieCore
import WidgetKit

struct DayEntry: TimelineEntry {
    let date: Date
    let day: DaySnapshot
}

/// The numbers the app wrote last, and an empty day from midnight on.
struct DayProvider: TimelineProvider {
    func placeholder(in context: Context) -> DayEntry { DayEntry(date: .now, day: .example) }

    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) {
        let isNew = context.isPreview && SharedFolder.readSnapshot() == nil
        completion(isNew ? placeholder(in: context) : entry(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        let midnight = Day(.now, calendar: .current).adding(1).start(in: .current)
        completion(Timeline(entries: [entry(at: .now), entry(at: midnight)], policy: .atEnd))
    }

    private func entry(at date: Date) -> DayEntry {
        DayEntry(date: date, day: (SharedFolder.readSnapshot() ?? DaySnapshot()).fresh(on: Day(date, calendar: .current)))
    }
}

private extension DaySnapshot {
    /// For the widget gallery, before the user has a diary.
    static let example = DaySnapshot(
        calories: Part(eaten: 1241, goal: 2050), protein: Part(eaten: 73, goal: 128), carbs: Part(eaten: 145, goal: 205),
        fat: Part(eaten: 41, goal: 80), loggingStreak: 12, goalStreak: 5)
}
