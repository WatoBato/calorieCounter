import CalorieCore
import SwiftUI

/// Reads a photo of a nutrition label and lets the user check the figures.
struct LabelView: View {
    let photo: Data
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var reading: LabelReading?
    @State private var isNoLabel = false

    var body: some View {
        Group {
            if let reading {
                LabelForm(reading: reading, photo: isNoLabel ? nil : photo)
            } else if isNoLabel {
                LabelNotice(icon: .label, line: "There is no nutrition label in this photo.") {
                    WideButton("Take another") { dismiss() }
                    WideButton("Type it in", isMain: false) { reading = LabelReading(basis: .serving) }
                }
            } else {
                ProgressView().controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.group)
        .navigationTitle("Label")
        .navigationBarTitleDisplayMode(.inline)
        .task { if reading == nil, !isNoLabel { await read() } }
    }

    /// With the AI when it is quick to answer, else on the phone.
    private func read() async {
        if let client = model.quickClient {
            do {
                reading = try await LabelReader(client: client).read(MealPhoto(data: photo, mediaType: .jpeg))
                isNoLabel = reading == nil
                return
            } catch {
                guard !Task.isCancelled else { return }
            }
        }
        reading = await LabelText.reading(in: photo)
        isNoLabel = reading == nil
    }
}

/// The figures of a label, to check or to type in.
private struct LabelForm: View {
    /// Nil when the figures don't come from a photo.
    private let photo: Data?
    /// The other choice beside "Per serving".
    private let hundred: LabelReading.Basis
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var reading: LabelReading
    @State private var keeps = false
    @State private var logged = 0
    @FocusState private var focus: LabelReading.Figure?

    init(reading: LabelReading, photo: Data?) {
        self.photo = photo
        _reading = State(initialValue: reading)
        let isLiquid = reading.basis == .per100ml || reading.basis == .serving && reading.servingText?.lowercased().contains("ml") == true
        hundred = isLiquid ? .per100ml : .per100g
    }

    private var unit: String { hundred == .per100ml ? "ml" : "g" }

    /// One serving, or 100 g when the label names none. Nil while something is missing.
    private var meal: MealAnalysis? {
        let grams = reading.servingAmount ?? 100, title = name.trimmingCharacters(in: .whitespaces)
        guard let per100 = reading.per100, grams > 0, grams <= 10_000 else { return nil }
        return MealAnalysis(
            name: title.isEmpty ? String(localized: "Packaged food") : title, grams: grams, per100: per100, source: .user,
            kind: hundred == .per100ml ? .drink : .food)
    }

    private var saveTitle: LocalizedStringKey {
        if let meal { "Save \(meal.total.kcal.whole) calories" } else { "Save" }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                TextField("Name", text: $name).font(.system(size: 17)).padding(.horizontal, 18).frame(height: 56).card()
                PillPicker([(.serving, "Per serving"), (hundred, hundred == .per100ml ? "Per 100 ml" : "Per 100 g")], selection: $reading.basis)
                RowGroup {
                    row("Serving size", .servingAmount, unit: unit, isNeeded: reading.basis == .serving)
                    row("Calories", .kcal, unit: "", isNeeded: true)
                    row("Protein", .protein, isNeeded: true)
                    row("Carbs", .carbs, isNeeded: true)
                    row("Fat", .fat, isNeeded: true)
                }
                RowGroup {
                    row("Fiber", .fiber)
                    row("Sugar", .sugar)
                    row("Saturated fat", .saturatedFat)
                    row("Sodium", .sodiumMg, unit: "mg")
                }
                RowGroup { SwitchRow("Keep in My foods", isOn: $keeps) }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaBar(edge: .bottom) {
            WideButton(saveTitle, action: save).disabled(meal == nil).padding(.horizontal, 20).accessibilityIdentifier("save")
        }
        .sensoryFeedback(.success, trigger: logged)
    }

    private func row(_ title: LocalizedStringKey, _ figure: LabelReading.Figure, unit: String = "g", isNeeded: Bool = false) -> some View {
        ValueRow(title) {
            HStack(spacing: 4) {
                if reading.unsure.contains(figure.rawValue) || photo != nil && isNeeded && reading[figure] == nil {
                    Text("Check").font(.system(size: 13, weight: .semibold)).foregroundStyle(.ink)
                        .padding(.horizontal, 10).frame(height: 26).background(.track, in: .capsule)
                }
                LabelField(value: value(figure)).focused($focus, equals: figure)
                if !unit.isEmpty { Text(unit) }
            }
        }
        .onTapGesture { focus = figure }
    }

    /// A figure that the user has typed is sure.
    private func value(_ figure: LabelReading.Figure) -> Binding<Double?> {
        Binding { reading[figure] } set: { value in
            reading[figure] = value
            reading.unsure.removeAll { $0 == figure.rawValue }
        }
    }

    private func save() {
        guard let meal else { return }
        let new = model.newMeal(meal, origin: .label)
        model.log(new, photo: photo)
        if keeps {
            let food = SavedFood(meal: meal, photo: model.diary.meal(new.id)?.photo, isOwn: true)
            model.change { $0.about.saved.insert(food, at: 0) }
        }
        logged += 1
        model.cover = nil
    }
}

/// A number to type. It counts from the first digit, without a return key.
private struct LabelField: View {
    @Binding var value: Double?
    @State private var text: String

    init(value: Binding<Double?>) {
        _value = value
        _text = State(initialValue: value.wrappedValue?.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) ?? "")
    }

    var body: some View {
        TextField("Add", text: $text)
            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().foregroundStyle(.ink)
            .frame(width: 80)
            .onChange(of: text) { value = try? Double(text, format: .number) }
    }
}

/// One line on an empty screen, and what to do next.
struct LabelNotice<Buttons: View>: View {
    let icon: IconName
    let line: LocalizedStringKey
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 18) {
            Icon(icon, size: 40).foregroundStyle(.muted)
            Text(line).font(.system(size: 20, weight: .semibold)).foregroundStyle(.ink).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) { VStack(spacing: 10) { buttons }.padding(.horizontal, 20) }
    }
}

#if DEBUG
#Preview {
    var reading = LabelReading(basis: .serving)
    (reading.servingAmount, reading.kcal, reading.protein, reading.carbs, reading.fat, reading.sodiumMg) = (30, 140, 4, 18, 6, 210)
    reading.unsure = ["sodiumMg"]
    return NavigationStack { LabelForm(reading: reading, photo: Data()).background(.group) }.sampled()
}
#endif
