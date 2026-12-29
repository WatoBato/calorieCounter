import CalorieCore
import SwiftUI

/// The rest of a day: other nutrients, water, steps, exercise and the health score.
struct DayView: View {
    let day: Day
    @Environment(AppModel.self) private var model

    private var record: DayRecord { model.diary[day] }
    private var plan: GoalPlan? { model.diary.plan(on: day) }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if record.hasFood { nutrients }
                water
                if record.steps != nil || !record.exercises.isEmpty { activity }
                credits
                if let score = plan.flatMap({ record.healthScore(minimumKcal: $0.minimumKcal) }) { health(score) }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .animation(.snappy, value: record)
        }
        .background(.group)
        .navigationTitle(model.title(of: day))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var nutrients: some View {
        let total = record.total
        return RowGroup {
            nutrient("Fiber", total.fiber, .fiber, goal: plan?.fiber)
            nutrient("Sugar", total.sugar, .sugar, goal: plan?.sugarLimit)
            nutrient("Sodium", total.sodium, .sodium, goal: plan?.sodiumLimit, unit: "mg")
            if total.saturatedFat != nil { nutrient("Saturated fat", total.saturatedFat, .saturatedFat) }
        }
    }

    private func nutrient(
        _ title: LocalizedStringKey, _ amount: Double?, _ detail: Nutrients.Detail, goal: Int? = nil, unit: String = "g"
    ) -> some View {
        ValueRow(title) {
            if let amount {
                let text = figures(amount, of: goal.map(Double.init), unit)
                if record.total.partial.contains(detail) { Text("At least \(text)") } else { Text(text) }
            } else {
                Text("Unknown")
            }
        }
        .monospacedDigit()
    }

    /// "18 / 30 g", or "18 g" without a goal.
    private func figures(_ amount: Double, of goal: Double?, _ unit: String) -> String {
        goal.map { "\(amount.whole) / \($0.whole) \(unit)" } ?? "\(amount.whole) \(unit)"
    }

    private var water: some View {
        RowGroup {
            HStack(spacing: 12) {
                Icon(.water)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Water").font(.system(size: 17))
                    Text(waterText).smallStyle().monospacedDigit().contentTransition(.numericText())
                }
                Spacer(minLength: 0)
                if !record.water.isEmpty {
                    waterButton(Image(systemName: "minus").font(.system(size: 17, weight: .medium))) { model.removeLastWater(on: day) }
                }
                waterButton(Icon(.plus, size: 20)) {
                    // The sheet logs on the day that Today shows, which moves on at midnight.
                    model.shownDay = day
                    model.panel = .water
                }
            }
            .foregroundStyle(.ink)
            .frame(minHeight: 68)
        }
    }

    private var waterText: String {
        let isUs = model.settings.units == .us
        func shown(_ ml: Double) -> Double { isUs ? Water.flOz(ml: ml) : ml }
        return figures(shown(record.waterMl), of: plan.map { shown(Double($0.waterMl)) }, isUs ? "fl oz" : "ml")
    }

    private func waterButton(_ icon: some View, action: @escaping () -> Void) -> some View {
        Button(action: action) { icon.frame(width: 44, height: 44).background(.track, in: .circle).contentShape(.circle) }.buttonStyle(.plain)
    }

    private var activity: some View {
        RowGroup {
            if let steps = record.steps { ValueRow("Steps", icon: .steps) { Text(steps, format: .number) } }
            ForEach(record.exercises) { exercise in
                Menu {
                    RowAction("Delete", .trash, role: .destructive) { model.delete(exercise) }
                } label: {
                    HStack(spacing: 12) {
                        Icon(.run)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(exercise.name)
                            if let minutes = exercise.minutes { Text("\(minutes.whole) min").smallStyle() }
                        }
                        Spacer(minLength: 8)
                        Text("\(exercise.kcal.whole) cal").foregroundStyle(.muted)
                        Icon(.more, size: 20).foregroundStyle(.mid)
                    }
                    .font(.system(size: 17)).foregroundStyle(.ink)
                    .frame(minHeight: 60).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Calories that exercise and yesterday add to the goal.
    @ViewBuilder private var credits: some View {
        let settings = model.settings
        if settings.addsBurned || settings.rollsOver, let budget = model.diary.budget(on: day, calendar: model.calendar) {
            RowGroup {
                if settings.addsBurned { ValueRow("Added for exercise", icon: .burn) { Text("\(budget.burnedCredit.whole) cal") } }
                if settings.rollsOver { ValueRow("Rolled over", icon: .repeat) { Text("\(budget.rolledOver.whole) cal") } }
            }
        }
    }

    private func health(_ score: HealthScore) -> some View {
        RowGroup {
            VStack(alignment: .leading, spacing: 1) {
                ValueRow("Health score") { Text("\(score.value) / \(score.outOf)") }
                ForEach(score.reasons.prefix(2), id: \.self) { reason in Text(reason.text).smallStyle() }
            }
            .padding(.bottom, score.reasons.isEmpty ? 0 : 14)
        }
    }
}
