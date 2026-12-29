import CalorieCore
import SwiftUI

/// What the user can tell the AI about a meal: a note, the place, the container, sizes and weight.
struct DetailsView: View { @Binding var request: MealRequest; var body: some View { Text("Details") } }
