import CalorieCore
import SwiftUI

/// The screens of the first launch, in order.
enum StartStep: CaseIterable { case goal, sex, birthDate, height, weight, target, pace, workouts, diet, plan, provider, tip }

/// What the user has answered so far. Choices start empty, and wheels start in the middle.
@Observable
final class StartAnswers {
    var goal: Profile.Goal? {
        // A target to lose does not fit a goal to gain.
        didSet { if goal != oldValue { chosenTargetKg = nil } }
    }
    var sex: Profile.Sex?
    var birthDate = Calendar.autoupdatingCurrent.date(byAdding: .year, value: -30, to: .now) ?? .now
    var units: CalorieCore.Settings.Units = Locale.current.measurementSystem == .us ? .us : .metric
    var heightCm = 170.0
    var weightKg = 70.0
    private var chosenTargetKg: Double?
    /// Which one of `paces`.
    var pace: Int?
    var workouts: Profile.Workouts?
    var diet = Profile.Diet.balanced
    /// Calories set by hand.
    var kcal: Int?
    var setsUpAI: Bool?

    /// Starts 5% from today's weight, and not too low for the height.
    var targetKg: Double {
        get { chosenTargetKg ?? (goal == .gain ? weightKg * 1.05 : max(weightKg * 0.95, GoalPlanner.lowestTargetKg(heightCm: heightCm))) }
        set { chosenTargetKg = newValue }
    }

    /// Three to choose from, in the user's own unit a week.
    var paces: [Double] {
        if goal == .gain { units == .us ? [0.25, 0.5, 0.75] : [0.1, 0.25, 0.4] } else { units == .us ? [0.5, 1, 1.5] : [0.25, 0.5, 0.75] }
    }

    func isAnswered(_ step: StartStep) -> Bool {
        switch step {
        case .goal: goal != nil
        case .sex: sex != nil
        case .pace: pace != nil
        case .workouts: workouts != nil
        case .provider: setsUpAI != nil
        default: true
        }
    }

    func profile(calendar: Calendar) -> Profile {
        let weekly = paces[pace ?? 1]
        return Profile(
            sex: sex ?? .unspecified, birthDate: Day(birthDate, calendar: calendar), heightCm: heightCm, weightKg: weightKg,
            workouts: workouts ?? .zeroToTwo, goal: goal ?? .maintain, targetWeightKg: targetKg,
            paceKgPerWeek: units == .us ? BodyUnits.kilograms(pounds: weekly) : weekly, diet: diet)
    }

    func plan(on now: Date, calendar: Calendar) -> Result<GoalPlan, PlanRefusal> {
        let profile = profile(calendar: calendar)
        do {
            let plan = try GoalPlanner.plan(for: profile, on: now, calendar: calendar)
            return .success(kcal.map { plan.changed(toKcal: $0, for: profile, on: now, calendar: calendar) } ?? plan)
        } catch {
            return .failure(error)
        }
    }
}

extension PlanRefusal {
    /// The screen where the user can put it right.
    var step: StartStep {
        switch self {
        case .badInput(.age): .birthDate
        case .badInput(.height): .height
        case .badInput(.weight), .alreadyUnderweight: .weight
        case .badInput(.targetWeight), .targetUnderweight, .targetDoesNotFitGoal: .target
        case .badInput(.pace): .pace
        case .noSafeDeficit: .workouts
        }
    }
}
