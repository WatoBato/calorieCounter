import CalorieCore
import SwiftUI

/// A meal in the diary, by id. Empty when it is gone.
struct MealScreen: View { let id: UUID; var body: some View { Text("Meal") } }

/// A meal before or after logging: photo, calories, range, items and label.
struct MealView: View { @State var draft: Draft; let isNew: Bool; var body: some View { Text(draft.meal.meal.title) } }
