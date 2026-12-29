import CalorieCore
import SwiftUI

/// A new weigh-in. The wheels start at the last one.
struct WeightView: View {
    @Environment(AppModel.self) private var model
    /// Nil until the user turns a wheel.
    @State private var picked: Double?
    @State private var isSaved = false

    private var kg: Double { picked ?? model.diary.weightKg ?? 70 }

    var body: some View {
        NavigationStack {
            SettingsPage("Weight") {
                if let last = model.diary.about.weights.last {
                    let date = last.day.noon(in: model.calendar).formatted(.dateTime.day().month())
                    Text("Last \(last.kg.asWeight(model.settings.units)), \(date)").smallStyle()
                }
                StartWeightWheels(kg: Binding { kg } set: { picked = $0 }, units: model.settings.units)
                WideButton("Save") {
                    // A second tap on the way out does nothing.
                    guard model.panel != nil else { return }
                    model.log(weightKg: kg)
                    isSaved = true
                    model.panel = nil
                }
            }
            .closeButton { model.panel = nil }
        }
        .presentationBackground(.group)
        .presentationDetents([.height(430)])
        .sensoryFeedback(.success, trigger: isSaved)
    }
}
