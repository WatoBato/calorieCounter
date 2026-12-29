import CalorieCore
import Foundation
import UserNotifications

/// Notifications: reminders, a limit that has reset, and a meal counted while the app was closed.
enum Notices {
    private static let center = UNUserNotificationCenter.current()
    private static var taps: Taps?
    /// The times set since the app started.
    private static var reminders: [Int]?
    /// iOS holds 64 waiting notices at most.
    private static let mostReminders = 60

    /// Opens Today when the user taps a notice. Call once, before the app has finished launching.
    static func openToday(in model: AppModel) {
        taps = Taps(model: model)
        center.delegate = taps
    }

    static func ask() async -> Bool { (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false }

    /// One a day at each time. They repeat by themselves, so logging does not change them.
    static func setReminders(_ settings: Settings) {
        let times = Array(Set(settings.remindsMe ? settings.reminderTimes : []).sorted().prefix(mostReminders))
        guard times != reminders else { return }
        reminders = times
        for (index, minutes) in times.enumerated() {
            let time = DateComponents(hour: minutes / 60, minute: minutes % 60)
            add("reminder\(index)", String(localized: "What did you eat?"), at: UNCalendarNotificationTrigger(dateMatching: time, repeats: true))
        }
        center.removePendingNotificationRequests(withIdentifiers: (times.count..<mostReminders).map { "reminder\($0)" })
    }

    /// Nil takes the notice back.
    static func limitResets(at date: Date?) {
        guard let wait = date?.timeIntervalSinceNow, wait > 0 else { return center.removePendingNotificationRequests(withIdentifiers: ["limit"]) }
        add("limit", String(localized: "Your limit has reset"), at: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false))
    }

    /// Takes back what still shows in Notification Center.
    static func clear() { center.removeAllDeliveredNotifications() }

    static func counted(_ meal: LoggedMeal) {
        add(meal.id.uuidString, String(localized: "\(meal.meal.title), \(meal.meal.total.kcal.whole) calories"))
    }

    /// Takes the place of a waiting notice with the same id. Without a trigger it shows at once.
    private static func add(_ id: String, _ text: String, at trigger: UNNotificationTrigger? = nil) {
        let content = UNMutableNotificationContent()
        // iOS reads a single percent sign, as in "2% milk", as the start of a format.
        content.body = text.replacing("%", with: "%%")
        content.sound = .default
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}

private final class Taps: NSObject, UNUserNotificationCenterDelegate {
    private let model: AppModel

    init(model: AppModel) { self.model = model }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping @Sendable () -> Void
    ) {
        Task { @MainActor in
            model.open(.today)
            done()
        }
    }
}
