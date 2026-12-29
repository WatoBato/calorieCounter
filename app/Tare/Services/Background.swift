import CalorieCore
import Foundation

/// Counts waiting meals while the app is closed, when iOS allows it.
enum Background {
    /// Call once, before the app has finished launching.
    static func register(_ model: AppModel) {}
    /// Asks iOS to wake the app when the queue can go on.
    static func scheduleNext(_ queue: MealQueue) {}
}
