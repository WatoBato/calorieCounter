import CalorieCore
import SwiftUI

// Where the user can go in the app.

enum AppTab: String, Hashable { case today, progress, you }

/// Screens pushed onto a tab.
enum Route: Hashable {
    case meal(UUID)
    /// The day's other nutrients, water, steps and exercise.
    case day(Day)
    case streaks, milestones
    case dailyGoal, weightGoal, personalDetails, reminders, exportAndPrivacy, provider
}

enum CameraMode: String, Hashable, CaseIterable { case photo, barcode, label }
enum SearchTab: String, Hashable, CaseIterable { case recent, saved, mine }

/// Screens that cover everything.
enum Cover: Hashable, Identifiable {
    case camera(CameraMode)
    /// The photo library, then the details sheet.
    case photos
    case search(SearchTab)

    var id: Self { self }
}

/// Small sheets.
enum Panel: String, Hashable, Identifiable {
    case describe, exercise, water, weight

    var id: Self { self }
}

/// A meal on screen that is not in the diary yet: a scanned product, a label, a food from search.
struct Draft: Identifiable, Hashable {
    var meal: LoggedMeal
    var photo: Data?

    var id: UUID { meal.id }
    static func == (left: Draft, right: Draft) -> Bool { left.id == right.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
