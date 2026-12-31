import CalorieCore
import SwiftUI

/// The numbers and the foods of a meal.
struct MealSummary: View {
    let meal: LoggedMeal
    let edit: ((inout LoggedMeal) -> Void) -> Void
    let open: (MealPanel) -> Void
    @Environment(AppModel.self) private var model
    @State private var isNaming = false
    @State private var name = ""

    private var total: Nutrients { meal.meal.total }
    /// The AI's answer takes the place of the meal, so a change made now would be lost.
    private var isLocked: Bool { model.isBeingModified(meal) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title.disabled(isLocked)
            calories
            RangeBar(range: meal.meal.kcalRange, kcal: total.kcal).padding(.top, 14)
            macros.padding(.top, 12)
            MealNote(meal: meal, open: open)
            items.disabled(isLocked).padding(.top, 10)
            amounts.padding(.top, 14)
        }
        .foregroundStyle(.ink)
        .animation(.snappy, value: total)
    }

    private var title: some View {
        Button {
            name = meal.meal.title
            isNaming = true
        } label: {
            Text(meal.meal.title).font(.system(size: 17, weight: .medium)).foregroundStyle(.muted).multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .alert("Name", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = name.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { edit { $0.meal.title = name } }
            }
        }
    }

    private var calories: some View {
        HStack(alignment: .lastTextBaseline) {
            Text(total.kcal.whole).bigNumberStyle().contentTransition(.numericText())
            Spacer()
            Text("calories").font(.system(size: 17)).foregroundStyle(.muted)
        }
        .lineLimit(1).minimumScaleFactor(0.5)
    }

    private var macros: some View {
        HStack(spacing: 0) {
            macro(.protein, total.protein, "Protein")
            Spacer(minLength: 8)
            macro(.carbs, total.carbs, "Carbs")
            Spacer(minLength: 8)
            macro(.fat, total.fat, "Fat")
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }

    private func macro(_ icon: IconName, _ grams: Double, _ name: LocalizedStringKey) -> some View {
        HStack(spacing: 5) {
            Icon(icon, size: 24).foregroundStyle(icon.color).padding(.trailing, 3)
            Text("\(grams.whole) g").font(.system(size: 17, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
            Text(name).font(.system(size: 15)).foregroundStyle(.muted)
        }
    }

    private var items: some View {
        VStack(spacing: 0) {
            ForEach(meal.meal.items) { item in
                Button { open(.item(item)) } label: { MealItemRow(item: item) }
                Thin()
            }
            Button { open(.addItem) } label: {
                HStack(spacing: 10) {
                    Icon(.plus, size: 20)
                    Text("Add item").font(.system(size: 17, weight: .medium))
                    Spacer()
                }
                .frame(minHeight: 57).contentShape(.rect)
            }
            .accessibilityIdentifier("addItem")
        }
        .buttonStyle(.plain)
    }

    private var amounts: some View {
        VStack(spacing: 0) {
            Stepper(value: binding(\.servings), in: 0.25...max(50, meal.meal.servings), step: 0.25) {
                ValueRow("Servings") {
                    Text(meal.meal.servings.formatted(.number.precision(.fractionLength(0...2)))).monospacedDigit().padding(.trailing, 6)
                }
            }
            .disabled(isLocked)
            Thin()
            ValueRow("Amount eaten") {
                Picker("Amount eaten", selection: binding(\.shareEaten)) {
                    ForEach(Set([0.25, 0.5, 0.75, 1, meal.meal.shareEaten]).sorted(), id: \.self) { share in
                        Text(share.formatted(.percent.precision(.fractionLength(0)))).tag(share)
                    }
                }
                .labelsHidden().tint(.muted).padding(.trailing, -12)
            }
            .disabled(isLocked)
            Thin()
            Button { open(.sources) } label: {
                ValueRow("Health score and sources") { Icon(.chevron, size: 16).foregroundStyle(.mid) }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sources")
        }
        .padding(.horizontal, 18)
        .background(.tile, in: .rect(cornerRadius: 24))
    }

    private func binding(_ path: WritableKeyPath<MealAnalysis, Double>) -> Binding<Double> {
        Binding { meal.meal[keyPath: path] } set: { value in edit { $0.meal[keyPath: path] = value } }
    }
}

/// One food: name, macros, calories and grams.
struct MealItemRow: View {
    let item: MealItem

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: 17, weight: .medium)).multilineTextAlignment(.leading)
                MacroLine(item.nutrients)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                Text(item.nutrients.kcal.whole).font(.system(size: 17, weight: .semibold))
                Text("\(item.grams.whole) g").smallStyle()
            }
            .monospacedDigit()
        }
        .padding(.vertical, 8).frame(minHeight: 57).contentShape(.rect)
    }
}

/// The likely calories: a band from low to high, with a dot at our figure. Nothing when the figure is exact.
private struct RangeBar: View {
    let range: ClosedRange<Double>
    let kcal: Double

    var body: some View {
        if range.upperBound - range.lowerBound >= 1 {
            Canvas { context, size in
                // The band takes the middle 47% of the bar.
                let width = range.upperBound - range.lowerBound
                func x(_ value: Double) -> CGFloat { 7 + (0.267 + 0.466 * (value - range.lowerBound) / width) * (size.width - 14) }
                func stroke(from start: CGFloat, to end: CGFloat, _ color: Color) {
                    let line = Path { $0.addLines([CGPoint(x: start, y: 11), CGPoint(x: end, y: 11)]) }
                    context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                }
                func dot(_ radius: CGFloat, _ color: Color) {
                    let box = CGRect(x: x(kcal) - radius, y: 11 - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: box), with: .color(color))
                }
                stroke(from: 4, to: size.width - 4, .track)
                stroke(from: x(range.lowerBound), to: x(range.upperBound), .mid)
                dot(10.5, .base)
                dot(7.5, .ink)
                for end in [range.lowerBound, range.upperBound] {
                    context.draw(Text(end.whole).font(.system(size: 13)).foregroundStyle(.muted), at: CGPoint(x: x(end), y: 33))
                }
            }
            .frame(height: 42)
        }
    }
}

/// One line on what the AI is doing with this meal, or the question it still has.
private struct MealNote: View {
    let meal: LoggedMeal
    let open: (MealPanel) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        if let waiting = model.queue.meals.first(where: { $0.id == meal.id }) {
            // A routine that has the meal in hand goes on through a limit.
            let isPaused = waiting.relayId == nil && (model.queue.pausedUntil.map { $0 > model.now } ?? false)
            VStack(alignment: .leading, spacing: 10) {
                if let problem = waiting.problem { Text(problem) } else if isPaused {
                    if model.queue.isAtLimit { Text("Waiting for your limit to reset") } else { Text("Waiting to try again") }
                } else {
                    HStack(spacing: 10) {
                        TurningRing()
                        Text("Counting again")
                    }
                }
                HStack(spacing: 24) {
                    if waiting.problem != nil || isPaused {
                        if model.hasProvider { Button("Try again") { model.retry() } } else { Button("Set up") { model.setUpAI() } }
                    }
                    Button("Discard") { model.drop(waiting) }
                }
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.ink)
            }
            .buttonStyle(.plain).font(.system(size: 15)).foregroundStyle(.muted).padding(.top, 14)
        } else if let question = meal.meal.question {
            Button { open(.modify(question: question)) } label: {
                HStack(spacing: 10) {
                    Text(question).font(.system(size: 15)).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Icon(.chevron, size: 16)
                }
                .foregroundStyle(.muted).padding(.top, 14).padding(.bottom, 4).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}
