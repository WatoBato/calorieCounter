import CalorieCore
import SwiftUI

/// The plan we made, with calories that the user can change.
struct StartPlan: View {
    let plan: GoalPlan
    let answers: StartAnswers

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 0) {
                Text(plan.kcal, format: .number).bigNumberStyle(76).contentTransition(.numericText(value: Double(plan.kcal)))
                Text("calories a day").font(.system(size: 17)).foregroundStyle(.muted)
                Stepper("Calories", value: Binding { plan.kcal } set: { answers.kcal = $0 / 10 * 10 }, in: plan.leastKcal...20_000, step: 10)
                    .labelsHidden().padding(.top, 20)
            }
            HStack(spacing: 10) {
                NumberTile("\(plan.protein) g", "Protein", icon: .protein)
                NumberTile("\(plan.carbs) g", "Carbs", icon: .carbs)
                NumberTile("\(plan.fat) g", "Fat", icon: .fat)
            }
            if let date = plan.goalDate {
                HStack(spacing: 10) {
                    Icon(.target)
                    Text("\(target) by \(date, format: .dateTime.day().month(.wide).year())").font(.system(size: 17, weight: .medium))
                }
            }
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(notes, id: \.self) { Text($0) }
                }
                .font(.system(size: 15)).foregroundStyle(.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(.snappy, value: plan.kcal)
    }

    private var target: String {
        answers.units == .us ? "\(BodyUnits.pounds(kilograms: answers.targetKg).short) lb" : "\(answers.targetKg.short) kg"
    }

    /// The cap on protein changes nothing for the user, so it stays out.
    private var notes: [String] {
        plan.notes.filter { if case .proteinCapped = $0 { false } else { true } }.map(\.text)
    }
}
