import CalorieCore
import SwiftUI

// The two goals at the top of You: a big ring, and what it stands for beside it.

private struct GoalCard<Inside: View, Beside: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let ring: Inside
    @ViewBuilder let beside: Beside

    var body: some View {
        HStack(spacing: 20) {
            ring.frame(width: 136, height: 136)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(title).font(.system(size: 17, weight: .semibold))
                    Spacer(minLength: 0)
                    Icon(.chevron, size: 16).foregroundStyle(.mid)
                }
                .padding(.bottom, 10)
                beside
            }
        }
        .foregroundStyle(.ink)
        .padding(18)
        .card()
        .contentShape(.rect(cornerRadius: 26))
    }
}

/// The calories of a day, in a ring split by where they come from.
struct DailyGoalCard: View {
    let plan: GoalPlan

    var body: some View {
        GoalCard(title: "Daily goal") {
            ZStack {
                MacroRing(protein: 4 * Double(plan.protein), carbs: 4 * Double(plan.carbs), fat: 9 * Double(plan.fat), width: 14)
                VStack(spacing: 0) {
                    Text(Double(plan.kcal).whole).bigNumberStyle(30).lineLimit(1).minimumScaleFactor(0.6)
                    Text("calories").smallStyle()
                }
                .padding(.horizontal, 20)
            }
        } beside: {
            VStack(alignment: .leading, spacing: 9) {
                line(.protein, plan.protein, "Protein")
                line(.carbs, plan.carbs, "Carbs")
                line(.fat, plan.fat, "Fat")
            }
        }
    }

    private func line(_ icon: IconName, _ grams: Int, _ name: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            Icon(icon, size: 21).foregroundStyle(icon.color)
            Text("\(grams) g").font(.system(size: 17, weight: .semibold)).monospacedDigit()
            Text(name).font(.system(size: 15)).foregroundStyle(.muted)
        }
        .lineLimit(1)
    }
}

/// The way from the first weight to the goal.
struct WeightGoalCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let units = model.settings.units
        GoalCard(title: "Weight goal") {
            if let goal = model.weightGoal {
                Ring(goal.share, width: 14, color: .good) {
                    VStack(spacing: 0) {
                        Text(goal.share.formatted(.percent.precision(.fractionLength(0)))).bigNumberStyle(30)
                        Text("there").smallStyle()
                    }
                }
            } else {
                Ring(1, width: 14, color: .good) { Icon(.scale, size: 40) }
            }
        } beside: {
            if let goal = model.weightGoal, let kg = model.diary.weightKg {
                Text(goal.target.asWeight(units, decimals: 0...1)).bigNumberStyle(30)
                if goal.share < 1 {
                    Text("\(abs(goal.target - kg).asWeight(units, decimals: 0...1)) to go").font(.system(size: 15)).foregroundStyle(.muted)
                    if let day = model.goalDay(goal) { Text(model.about(day)).font(.system(size: 15)).foregroundStyle(.muted) }
                } else {
                    Text("You are there").font(.system(size: 15)).foregroundStyle(.muted)
                }
            } else {
                Text("Hold").bigNumberStyle(30)
                if let kg = model.diary.weightKg { Text("\(kg.asWeight(units)) now").font(.system(size: 15)).foregroundStyle(.muted) }
            }
        }
    }
}

/// A ring in three colours, by share.
private struct MacroRing: View {
    let protein: Double
    let carbs: Double
    let fat: Double
    let width: CGFloat

    var body: some View {
        let sum = protein + carbs + fat
        ZStack {
            Circle().inset(by: width / 2).stroke(.track, lineWidth: width)
            if sum > 0 {
                arc(from: 0, to: protein / sum, .protein)
                arc(from: protein / sum, to: (protein + carbs) / sum, .carbs)
                arc(from: (protein + carbs) / sum, to: 1, .fat)
            }
        }
    }

    /// With a thin gap at each end.
    private func arc(from start: Double, to end: Double, _ color: Color) -> some View {
        Circle().inset(by: width / 2).trim(from: start + 0.006, to: max(start + 0.006, end - 0.006))
            .stroke(color, style: StrokeStyle(lineWidth: width)).rotationEffect(.degrees(-90))
    }
}
