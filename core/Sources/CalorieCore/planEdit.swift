import Foundation

extension GoalPlan {
    /// The least calories a person may set by hand. Under 18, or under a healthy weight, that is what holds their weight.
    public var leastKcal: Int {
        notes.contains(.underEighteen) || notes.contains(.underweight) ? max(minimumKcal, maintenanceKcal) : minimumKcal
    }

    /// What to tell the user about the plan. The cap on protein changes nothing for them, so it stays out.
    public var advice: [String] { notes.compactMap { if case .proteinCapped = $0 { nil } else { $0.text } } }

    /// The plan with calories set by hand, never under `leastKcal`. The macros keep their shares and the goal date moves.
    public func changed(toKcal wanted: Int, for profile: Profile, on today: Date, calendar: Calendar) -> GoalPlan {
        var plan = self
        plan.kcal = max(wanted, leastKcal)
        guard plan.kcal != kcal else { return self }
        let scale = Double(plan.kcal) / Double(kcal)
        for part in [\GoalPlan.protein, \.carbs, \.fat, \.fiber, \.sugarLimit] {
            plan[keyPath: part] = Int((Double(self[keyPath: part]) * scale).rounded())
        }
        plan.weeklyChangeKg = Double(plan.kcal - maintenanceKcal) * 7 / GoalPlanner.kcalPerKg
        // Five years, as in `WeightHistory`. Past that, or going the other way, there is no date.
        let days = ((profile.targetWeightKg - profile.weightKg) / plan.weeklyChangeKg * 7).rounded(.up)
        plan.goalDate = goal != .maintain && (1...5 * 365).contains(days) ? calendar.date(byAdding: .day, value: Int(days), to: today) : nil
        // The other notes tell how we came to our own number.
        plan.notes = notes.filter { [.underEighteen, .underweight, .ketoCare].contains($0) }
        return plan
    }
}
