import CalorieCore
import SwiftUI

/// Pick an activity, or say or type what it was.
struct ExerciseView: View {
    private enum Page: Hashable { case workout(Workout), describe, calories }

    @Environment(AppModel.self) private var model
    @State private var path: [Page] = []
    @State private var isSaved = false

    var body: some View {
        NavigationStack(path: $path) {
            SettingsPage("Exercise") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(Exercise.Activity.allCases) { tile($0) }
                }
            }
            .foot {
                HStack(spacing: 10) {
                    WideButton("Describe", isMain: false) { path = [.describe] }
                    WideButton("Type calories", isMain: false) { path = [.calories] }
                }
            }
            .closeButton { model.panel = nil }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .workout(let workout): WorkoutForm(workout: workout, save: save)
                // The answer can come after the user went back.
                case .describe: WorkoutWords { if path.last == .describe { path.append(.workout($0)) } }
                case .calories: CaloriesForm(save: save)
                }
            }
        }
        .presentationBackground(.group)
        .sensoryFeedback(.success, trigger: isSaved)
    }

    private func tile(_ activity: Exercise.Activity) -> some View {
        Button { path = [.workout(Workout(kind: .known(activity)))] } label: {
            VStack(spacing: 9) {
                Image(systemName: activity.symbol).font(.system(size: 25, weight: .medium)).frame(height: 30)
                Text(LocalizedStringKey(activity.title)).font(.system(size: 15, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(.ink)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity).frame(height: 96)
            .card(radius: 24)
            .contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
    }

    private func save(_ exercise: Exercise) {
        // A second tap on the way out does nothing.
        guard model.panel != nil else { return }
        model.log(exercise)
        isSaved = true
        model.panel = nil
    }
}

/// A workout that is not saved yet.
private struct Workout: Hashable {
    enum Kind: Hashable {
        case known(Exercise.Activity)
        /// From the AI, which found the effort too.
        case guessed(name: String, met: Double)
    }

    static let mostMinutes = 600

    let kind: Kind
    var effort = Exercise.Effort.medium
    var minutes = 30
    /// How far a run went, or 0. It says more than the effort.
    var meters = 0.0

    var title: String {
        switch kind {
        case .known(let activity): activity.title
        case .guessed(let name, _): name
        }
    }

    func exercise(at date: Date, weightKg: Double) -> Exercise {
        let minutes = Double(minutes)
        switch kind {
        case .guessed(let name, let met): return Exercise(date: date, name: name, met: met, minutes: minutes, weightKg: weightKg)
        case .known where meters > 0: return Exercise(date: date, runMeters: meters, minutes: minutes, weightKg: weightKg)
        case .known(let activity): return Exercise(date: date, activity: activity, effort: effort, minutes: minutes, weightKg: weightKg)
        }
    }
}

/// How hard and how long, with the calories worked out along the way.
private struct WorkoutForm: View {
    @State var workout: Workout
    let save: (Exercise) -> Void
    @Environment(AppModel.self) private var model
    @FocusState private var isTyping: Bool

    private var exercise: Exercise { workout.exercise(at: model.logDate, weightKg: model.diary.weightKg ?? 70) }

    var body: some View {
        SettingsPage(LocalizedStringKey(workout.title)) {
            VStack(spacing: 0) {
                Text(exercise.kcal.whole).bigNumberStyle(72).contentTransition(.numericText())
                Text("calories").font(.system(size: 17)).foregroundStyle(.muted)
            }
            .foregroundStyle(.ink)
            if case .known = workout.kind { PillPicker([(.low, "Low"), (.medium, "Medium"), (.high, "High")], selection: effort) }
            Picker("Minutes", selection: $workout.minutes) {
                ForEach(1...Workout.mostMinutes, id: \.self) { Text("\($0) min") }
            }
            .pickerStyle(.wheel).labelsHidden()
            if workout.kind == .known(.run) { distance }
        }
        .animation(.snappy, value: exercise.kcal)
        .foot { WideButton("Save") { save(exercise) } }
    }

    private var effort: Binding<Exercise.Effort> {
        Binding {
            workout.meters > 0 ? Exercise.runEffort(meters: workout.meters, minutes: Double(workout.minutes)) : workout.effort
        } set: {
            (workout.effort, workout.meters) = ($0, 0)
            isTyping = false
        }
    }

    private var distance: some View {
        let isUs = model.settings.units == .us
        let unit = isUs ? 1609.344 : 1000
        return RowGroup {
            ValueRow("Distance") {
                HStack(spacing: 4) {
                    NumberField(value: Binding { workout.meters / unit } set: { workout.meters = $0 * unit }, decimals: 1)
                        .multilineTextAlignment(.trailing).foregroundStyle(.ink).focused($isTyping)
                    Text(isUs ? "mi" : "km")
                }
            }
        }
    }
}

/// A workout in the user's own words.
private struct WorkoutWords: View {
    let found: (Workout) -> Void
    @Environment(AppModel.self) private var model
    @State private var words = ""
    @State private var dictation = Dictation()
    @State private var isReading = false
    @State private var problem: String?

    var body: some View {
        SettingsPage("Describe") {
            WordsField("45 minutes of hard tennis", text: $words, dictation: dictation)
            if isReading { ProgressView().frame(height: 56) } else {
                WideButton("Next") {
                    isReading = true
                    Task {
                        await dictation.stop()
                        await read()
                        isReading = false
                    }
                }
                .disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .alert(problem ?? "", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK") {} }
    }

    /// Asks the AI only when some of the words were not clear.
    private func read() async {
        let text = ExerciseText(words)
        var reason: LocalizedStringResource = "No activity found. Write what you did and for how long."
        if !text.isSure, let client = model.quickClient {
            do {
                let guess = try await ExerciseGuess.describe(words, with: client)
                found(Workout(kind: .guessed(name: guess.name, met: guess.met), minutes: whole(guess.minutes)))
                return
            } catch ModelError.badAnswer {
                // No workout in it, as far as the AI can tell.
            } catch {
                reason = "The AI did not answer. Try again, or pick an activity from the list."
            }
        }
        if let activity = text.activity {
            found(Workout(kind: .known(activity), effort: text.effort ?? .medium, minutes: whole(text.minutes ?? 30), meters: text.meters ?? 0))
        } else {
            problem = String(localized: reason)
        }
    }

    private func whole(_ minutes: Double) -> Int { Int(min(Double(Workout.mostMinutes), max(1, minutes.rounded()))) }
}

/// For a number from a watch or a machine.
private struct CaloriesForm: View {
    let save: (Exercise) -> Void
    @Environment(AppModel.self) private var model
    @State private var typed = ""
    @FocusState private var isTyping: Bool

    private var kcal: Double? { (try? Double(typed, format: .number)).flatMap { $0 > 0 && $0 <= 10_000 ? $0 : nil } }

    var body: some View {
        SettingsPage("Exercise") {
            VStack(spacing: 0) {
                TextField("0", text: $typed).bigNumberStyle(72).keyboardType(.numberPad).multilineTextAlignment(.center).focused($isTyping)
                Text("calories").font(.system(size: 17)).foregroundStyle(.muted)
            }
            .foregroundStyle(.ink)
            .padding(.top, 40)
        }
        .foot {
            WideButton("Save") {
                if let kcal { save(Exercise(date: model.logDate, name: String(localized: "Exercise"), minutes: nil, met: nil, kcal: kcal)) }
            }
            .disabled(kcal == nil)
        }
        .onAppear { isTyping = true }
    }
}

private extension View {
    /// Buttons that stay at the foot of a page.
    func foot(@ViewBuilder _ buttons: () -> some View) -> some View {
        safeAreaBar(edge: .bottom) { buttons().padding(.horizontal, 20).padding(.vertical, 8) }
    }
}

private extension Exercise.Activity {
    var symbol: String {
        switch self {
        case .run: "figure.run"
        case .weightLifting: "figure.strengthtraining.traditional"
        case .walking: "figure.walk"
        case .cycling: "figure.outdoor.cycle"
        case .swimming: "figure.pool.swim"
        case .yoga: "figure.yoga"
        case .hiit: "figure.highintensity.intervaltraining"
        case .rowing: "figure.rower"
        case .hiking: "figure.hiking"
        case .dancing: "figure.dance"
        case .soccer: "figure.soccer"
        case .basketball: "figure.basketball"
        case .tennis: "figure.tennis"
        case .stairs: "figure.stairs"
        }
    }
}
