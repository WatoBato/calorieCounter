import CalorieCore
import SwiftUI

/// One screen of the first launch.
struct StartQuestion: View {
    let step: StartStep
    @Bindable var answers: StartAnswers
    let next: (StartStep) -> Void
    let finish: () -> Void
    @Environment(AppModel.self) private var model

    private var plan: Result<GoalPlan, PlanRefusal> { answers.plan(on: model.now, calendar: model.calendar) }

    /// Why there can be no plan, on the screen where the user can put it right.
    private var refusal: PlanRefusal? {
        guard case .failure(let refusal) = plan, refusal.step == step, answers.isAnswered(step) else { return nil }
        return refusal
    }

    /// Without a target and a pace when the plan holds the weight, as it does for everyone under 18.
    private var steps: [StartStep] {
        guard case .success(let plan) = plan, plan.goal == .maintain else { return StartStep.allCases }
        return StartStep.allCases.filter { $0 != .target && $0 != .pace }
    }

    var body: some View {
        switch step {
        case .goal:
            page("Your goal") {
                StartChoices(choices: [(.lose, "Lose weight"), (.maintain, "Hold my weight"), (.gain, "Gain weight")], selection: $answers.goal)
            }
        case .sex:
            page("Sex") {
                StartChoices(choices: [(.female, "Female"), (.male, "Male"), (.unspecified, "Prefer not to say")], selection: $answers.sex)
            }
        case .birthDate:
            page("Birth date") {
                DatePicker("Birth date", selection: $answers.birthDate, in: ...model.now, displayedComponents: .date)
                    .datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity)
            }
        case .height:
            page("Height") {
                unitPicker
                StartHeightWheels(cm: $answers.heightCm, units: answers.units)
            }
        case .weight:
            page("Weight") {
                unitPicker
                StartWeightWheels(kg: $answers.weightKg, units: answers.units)
            }
        case .target:
            page("Target weight") { StartWeightWheels(kg: $answers.targetKg, units: answers.units) }
        case .pace:
            page("Pace") {
                StartChoices(choices: answers.paces.indices.map { (value: $0, title: paceTitle(answers.paces[$0])) }, selection: $answers.pace)
            }
        case .workouts:
            page("Workouts a week") {
                StartChoices(choices: [(.zeroToTwo, "0 to 2"), (.threeToFive, "3 to 5"), (.sixOrMore, "6 or more")], selection: $answers.workouts)
            }
        case .diet:
            page("Diet") { StartChoices(choices: diets, selection: Binding($answers.diet)) }
        case .plan:
            page("Your plan") {
                if case .success(let plan) = plan { StartPlan(plan: plan, answers: answers) }
            }
        case .provider:
            page("AI for photos") { StartChoices(choices: [(true, "Set up the AI"), (false, "Later")], selection: $answers.setsUpAI) }
        case .tip:
            StartTip(finish: finish)
        }
    }

    private var unitPicker: some View {
        PillPicker([(CalorieCore.Settings.Units.metric, "Metric"), (.us, "US")], selection: $answers.units)
    }

    private var diets: [(value: Profile.Diet, title: LocalizedStringKey)] {
        [
            (.balanced, "Balanced"), (.highProtein, "High protein"), (.lowCarb, "Low carb"), (.keto, "Keto"), (.pescatarian, "Pescatarian"),
            (.vegetarian, "Vegetarian"), (.vegan, "Vegan"),
        ]
    }

    private func paceTitle(_ pace: Double) -> LocalizedStringKey {
        answers.units == .us ? "\(pace.formatted()) lb a week" : "\(pace.formatted()) kg a week"
    }

    /// The question under the progress line, with Continue at the foot.
    private func page(_ title: LocalizedStringKey, @ViewBuilder question: () -> some View) -> some View {
        let steps = steps
        let place = (steps.firstIndex(of: step) ?? 0) + 1
        return ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text(title).titleStyle()
                question()
                if let refusal { refusalText(refusal) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            WideButton("Continue") {
                // New answers make a new plan.
                if steps[place] == .plan { answers.kcal = nil }
                next(steps[place])
            }
            .disabled(!answers.isAnswered(step) || refusal != nil)
            .padding(.horizontal, 20).padding(.bottom, 8)
        }
        .foregroundStyle(.ink)
        .background(.base)
        .toolbar {
            ToolbarItem(placement: .principal) { ProgressView(value: Double(place), total: Double(steps.count)).frame(width: 160) }
        }
    }

    private func refusalText(_ refusal: PlanRefusal) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(refusal.reason).foregroundStyle(.muted)
            if refusal == .alreadyUnderweight || refusal == .noSafeDeficit {
                Button("Hold my weight instead") { answers.goal = .maintain }.buttonStyle(.plain).fontWeight(.semibold)
            }
        }
        .font(.system(size: 17))
    }
}
