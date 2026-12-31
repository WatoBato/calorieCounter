import CalorieCore
import SwiftUI

/// First launch: a few questions, the plan, and the plus button.
struct StartView: View {
    @Environment(AppModel.self) private var model
    @State private var answers = StartAnswers()
    @State private var path: [StartStep] = []

    var body: some View {
        NavigationStack(path: $path) {
            screen(.goal).navigationDestination(for: StartStep.self) { screen($0) }
        }
    }

    private func screen(_ step: StartStep) -> some View {
        // A second quick tap on Continue does not open the same screen twice.
        StartQuestion(step: step, answers: answers, next: { if path.last != $0 { path.append($0) } }, finish: finish)
    }

    private func finish() {
        guard case .success(let plan) = answers.plan(on: model.now, calendar: model.calendar) else { return }
        var profile = answers.profile(calendar: model.calendar)
        // Under 18 the plan can hold the weight, whatever the user picked.
        if plan.goal == .maintain { (profile.goal, profile.targetWeightKg) = (.maintain, profile.weightKg) }
        let today = model.today
        model.change { diary in
            diary.setPlan(plan, profile: profile, today: today)
            diary.about.settings.units = answers.units
            diary.about.settings.hasStarted = true
        }
        model.log(weightKg: profile.weightKg)
        if answers.setsUpAI == true { (model.tab, model.path[.you]) = (.you, [.provider]) }
    }
}
