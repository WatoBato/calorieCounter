import CalorieCore
import Foundation

/// Notifications: reminders, a limit that has reset, and a meal counted while the app was closed.
enum Notices {
    static func ask() async -> Bool { false }
    static func setReminders(_ settings: Settings, hasLoggedToday: Bool) {}
    /// Nil takes the notice back.
    static func limitResets(at date: Date?) {}
    static func counted(_ meal: LoggedMeal) {}
}
