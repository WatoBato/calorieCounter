import CalorieCore
import SwiftUI

struct DailyGoalView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let plan = model.diary.about.plan, let person = model.person { DailyGoalEditor(plan, person) }
    }
}

struct WeightGoalView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let person = model.person { WeightGoalEditor(person) }
    }
}

struct PersonalDetailsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let person = model.person { PersonalDetailsEditor(person) }
    }
}

private extension AppModel {
    /// The user's profile at today's weight.
    var person: Profile? {
        var profile = diary.about.profile
        if let kg = diary.weightKg { profile?.weightKg = kg }
        return profile
    }

    func workOut(_ person: Profile) -> Result<GoalPlan, PlanRefusal> {
        do { return .success(try GoalPlanner.plan(for: person, on: now, calendar: calendar)) } catch { return .failure(error) }
    }
}

/// What the planner has to say, under the cards.
private struct NoteText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 15)).foregroundStyle(.ink).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
    }
}

private struct DailyGoalEditor: View {
    let saved: GoalPlan
    let person: Profile
    @State private var plan: GoalPlan
    /// What the macros scale from when the calories change.
    @State private var base: GoalPlan
    @State private var setByHand: Set<WritableKeyPath<GoalPlan, Int>> = []
    @State private var refusal: PlanRefusal?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    init(_ plan: GoalPlan, _ person: Profile) {
        saved = plan
        self.person = person
        _plan = State(initialValue: plan)
        _base = State(initialValue: plan)
    }

    var body: some View {
        SettingsPage("Daily goal", save: plan == saved ? nil : { save() }) {
            VStack(spacing: 0) {
                NumberField(value: calories).bigNumberStyle().multilineTextAlignment(.center).foregroundStyle(.ink)
                Text(plan.kcal > plan.leastKcal ? "calories a day" : "\(Double(plan.leastKcal).whole) is your safe minimum")
                    .font(.system(size: 15)).foregroundStyle(.muted)
            }
            .padding(.bottom, 12)
            RowGroup {
                NumberRow("Protein", icon: .protein, unit: "g", value: part(\.protein))
                NumberRow("Carbs", icon: .carbs, unit: "g", value: part(\.carbs))
                NumberRow("Fat", icon: .fat, unit: "g", value: part(\.fat))
            }
            if abs(macroKcal - Double(plan.kcal)) > 20 { NoteText(String(localized: "These add up to \(macroKcal.whole) calories.")) }
            RowGroup {
                NumberRow("Fiber", unit: "g", value: part(\.fiber))
                NumberRow("Sugar limit", unit: "g", value: part(\.sugarLimit))
                NumberRow("Sodium limit", unit: "mg", value: part(\.sodiumLimit))
                if model.settings.units == .metric {
                    NumberRow("Water", unit: "ml", value: part(\.waterMl))
                } else {
                    NumberRow("Water", unit: "fl oz", value: part(\.waterMl, perUnit: Water.mlPerFlOz))
                }
            }
            if let refusal { NoteText(refusal.reason) }
            WideButton("Work it out again", isMain: false, action: workItOut).padding(.top, 4)
        }
    }

    private var macroKcal: Double {
        Nutrients(kcal: 0, protein: Double(plan.protein), carbs: Double(plan.carbs), fat: Double(plan.fat)).macroEnergy
    }

    private var calories: Binding<Double> {
        Binding { Double(plan.kcal) } set: { kcal in
            var next = base.changed(toKcal: Int(kcal), for: person, on: model.now, calendar: model.calendar)
            for path in setByHand { next[keyPath: path] = plan[keyPath: path] }
            plan = next
        }
    }

    private func part(_ path: WritableKeyPath<GoalPlan, Int>, perUnit: Double = 1) -> Binding<Double> {
        Binding { Double(plan[keyPath: path]) / perUnit } set: { number in
            plan[keyPath: path] = Int((number * perUnit).rounded())
            setByHand.insert(path)
        }
    }

    private func workItOut() {
        switch model.workOut(person) {
        case .success(let fresh): (plan, base, setByHand, refusal) = (fresh, fresh, [], nil)
        case .failure(let reason): refusal = reason
        }
    }

    private func save() {
        model.change { $0.setPlan(plan, profile: nil, today: model.today) }
        dismiss()
    }
}

private struct WeightGoalEditor: View {
    let saved: Profile
    @State private var person: Profile
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    init(_ person: Profile) {
        saved = person
        _person = State(initialValue: person)
    }

    private var units: CalorieCore.Settings.Units { model.settings.units }

    var body: some View {
        let outcome = model.workOut(person)
        SettingsPage("Weight goal", save: person == saved ? nil : saving(outcome)) {
            PillPicker([(.lose, "Lose"), (.maintain, "Hold"), (.gain, "Gain")], selection: goal)
            if person.goal != .maintain {
                target
                RowGroup {
                    VStack(spacing: 0) {
                        ValueRow("Each week") { Text(person.paceKgPerWeek.asWeight(units, decimals: 0...2)).monospacedDigit() }
                        Slider(value: pace, in: units == .metric ? 0.1...1 : 0.2...2).padding(.bottom, 16)
                    }
                }
            }
            result(outcome)
        }
        .animation(.snappy(duration: 0.25), value: person.goal)
    }

    private var target: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                NumberField(value: targetWeight, decimals: 1).bigNumberStyle().fixedSize()
                Text(units == .metric ? "kg" : "lb").font(.system(size: 20)).foregroundStyle(.muted)
            }
            .foregroundStyle(.ink)
            Text("\(person.weightKg.asWeight(units)) now").font(.system(size: 15)).foregroundStyle(.muted)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private func result(_ outcome: Result<GoalPlan, PlanRefusal>) -> some View {
        switch outcome {
        case .success(let plan):
            RowGroup {
                if let date = plan.goalDate { ValueRow("Goal date") { Text(date, format: .dateTime.day().month(.wide).year()) } }
                ValueRow("Daily goal") { Text(Double(plan.kcal).whole).monospacedDigit() }
            }
            ForEach(plan.notes, id: \.text) { note in NoteText(note.text) }
        case .failure(let refusal):
            NoteText(refusal.reason)
        }
    }

    /// Moves the target to the right side of today's weight, so that a new direction starts with one that fits.
    private var goal: Binding<Profile.Goal> {
        Binding { person.goal } set: { goal in
            person.goal = goal
            guard goal != .maintain else { return }
            let fits = goal == .gain ? person.targetWeightKg > person.weightKg : person.targetWeightKg < person.weightKg
            if !fits {
                person.targetWeightKg = goal == .gain
                    ? person.weightKg * 1.05 : max(person.weightKg * 0.95, GoalPlanner.lowestTargetKg(heightCm: person.heightCm))
            }
            if person.paceKgPerWeek < 0.1 { person.paceKgPerWeek = 0.25 }
        }
    }

    private var targetWeight: Binding<Double> {
        guard units == .us else { return $person.targetWeightKg }
        return Binding { BodyUnits.pounds(kilograms: person.targetWeightKg) } set: { person.targetWeightKg = BodyUnits.kilograms(pounds: $0) }
    }

    /// In steps of 0.05 kg or 0.1 lb.
    private var pace: Binding<Double> {
        let (perKg, steps): (Double, Double) = units == .metric ? (1, 20) : (BodyUnits.pounds(kilograms: 1), 10)
        return Binding { person.paceKgPerWeek * perKg } set: { person.paceKgPerWeek = ($0 * steps).rounded() / steps / perKg }
    }

    /// Nil while there is no plan to save.
    private func saving(_ outcome: Result<GoalPlan, PlanRefusal>) -> (() -> Void)? {
        guard case .success(let plan) = outcome else { return nil }
        return {
            var profile = person
            // Under 18 the plan holds the weight, whatever the user picked.
            if plan.goal == .maintain { profile.goal = .maintain }
            model.change { $0.setPlan(plan, profile: profile, today: model.today) }
            dismiss()
        }
    }
}

private struct PersonalDetailsEditor: View {
    let saved: Profile
    @State private var person: Profile
    @State private var refusal: PlanRefusal?
    /// The new plan that the question is about.
    @State private var offer: GoalPlan?
    @State private var isAsking = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    init(_ person: Profile) {
        saved = person
        _person = State(initialValue: person)
    }

    var body: some View {
        SettingsPage("Personal details", save: person == saved ? nil : { save() }) {
            RowGroup {
                MenuRow("Sex", [(.female, "Female"), (.male, "Male"), (.unspecified, "Prefer not to say")], selection: $person.sex)
                ValueRow("Birth date") {
                    DatePicker("Birth date", selection: birthDate, in: ...model.now, displayedComponents: .date).labelsHidden()
                }
                if model.settings.units == .metric { NumberRow("Height", unit: "cm", value: $person.heightCm) } else { feetAndInches }
            }
            RowGroup {
                MenuRow(
                    "Workouts a week", [(.zeroToTwo, "0 to 2"), (.threeToFive, "3 to 5"), (.sixOrMore, "6 or more")], selection: $person.workouts)
                MenuRow(
                    "Diet",
                    [
                        (.balanced, "Balanced"), (.highProtein, "High protein"), (.lowCarb, "Low carb"), (.keto, "Keto"),
                        (.pescatarian, "Pescatarian"), (.vegetarian, "Vegetarian"), (.vegan, "Vegan"),
                    ], selection: $person.diet)
            }
            if let refusal { NoteText(refusal.reason) }
        }
        .onChange(of: person) { refusal = nil }
        .alert("Change your daily goal to \(Double(offer?.kcal ?? 0).whole)?", isPresented: $isAsking, presenting: offer) { plan in
            Button("Change") { store(plan) }
            Button("Keep \(Double(model.diary.about.plan?.kcal ?? 0).whole)", role: .cancel) { store(nil) }
        }
    }

    private var birthDate: Binding<Date> {
        Binding { person.birthDate.noon(in: model.calendar) } set: { person.birthDate = Day($0, calendar: model.calendar) }
    }

    private var feetAndInches: some View {
        let height = BodyUnits.feetAndInches(centimeters: person.heightCm)
        return ValueRow("Height") {
            HStack(spacing: 4) {
                part(Binding { Double(height.feet) } set: { setHeight(feet: $0, inches: Double(height.inches)) })
                Text("ft")
                part(Binding { Double(height.inches) } set: { setHeight(feet: Double(height.feet), inches: $0) })
                Text("in")
            }
        }
    }

    private func part(_ value: Binding<Double>) -> some View {
        NumberField(value: value).multilineTextAlignment(.trailing).foregroundStyle(.ink).frame(width: 40)
    }

    private func setHeight(feet: Double, inches: Double) { person.heightCm = BodyUnits.centimeters(feet: Int(feet), inches: inches) }

    private func save() {
        switch model.workOut(person) {
        case .success(let plan) where plan.kcal == model.diary.about.plan?.kcal: store(plan)
        case .success(let plan): (offer, isAsking) = (plan, true)
        case .failure(.badInput(let field)): refusal = .badInput(field)
        case .failure(let reason):
            // The details are right, but the weight goal no longer fits them.
            model.notice = reason.reason
            store(nil)
        }
    }

    /// Nil keeps the goal as it is.
    private func store(_ plan: GoalPlan?) {
        model.change { diary in
            if let plan { diary.setPlan(plan, profile: person, today: model.today) } else { diary.about.profile = person }
        }
        dismiss()
    }
}
