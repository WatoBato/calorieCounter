import CalorieCore
import SwiftUI

/// Which form is open. It saves under its own id, so that a second tap on the check adds nothing more.
struct OwnFoodForm: Identifiable {
    let id: UUID
    let isMeal: Bool
    /// Nil for something new.
    let entry: SavedFood?

    init(isMeal: Bool = false) {
        id = UUID()
        self.isMeal = isMeal
        entry = nil
    }

    /// A typed food is one item with the user's own figures, under its own name. All else was put together from other foods.
    init(entry: SavedFood) {
        let items = entry.meal.items
        id = entry.id
        isMeal = items.map(\.source) != [.user] || items[0].name != entry.meal.title
        self.entry = entry
    }
}

/// A food that the user types in from a label or a recipe.
struct OwnFoodView: View {
    let form: OwnFoodForm
    @Environment(AppModel.self) private var model
    @State private var food: TypedFood

    init(form: OwnFoodForm) {
        self.form = form
        _food = State(initialValue: form.entry.map { TypedFood($0.meal) } ?? TypedFood())
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                TextField("Name", text: $food.name).font(.system(size: 17)).padding(.horizontal, 18).frame(height: 56).card()
                RowGroup {
                    AmountRow("Serving", $food.grams)
                    AmountRow("Calories", $food.kcal, unit: "")
                    AmountRow("Protein", $food.protein)
                    AmountRow("Carbs", $food.carbs)
                    AmountRow("Fat", $food.fat)
                }
                RowGroup("Optional") {
                    AmountRow("Fiber", $food.fiber)
                    AmountRow("Sugar", $food.sugar)
                    AmountRow("Saturated fat", $food.saturatedFat)
                    AmountRow("Sodium", $food.sodium, unit: "mg")
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(.group)
        .safeAreaBar(edge: .top, spacing: 0) {
            OwnFoodHead(title: form.entry == nil ? "New food" : "Edit food", canSave: food.meal != nil) {
                if let meal = food.meal { model.keepOwn(meal, as: form) }
            }
        }
    }
}

/// Several foods under one name.
struct OwnMealView: View {
    let form: OwnFoodForm
    @Environment(AppModel.self) private var model
    @State private var name: String
    @State private var items: [MealItem]
    @State private var isPicking = false

    init(form: OwnFoodForm) {
        self.form = form
        _name = State(initialValue: form.entry?.meal.title ?? "")
        _items = State(initialValue: form.entry?.meal.items ?? [])
    }

    private var meal: MealAnalysis { MealAnalysis(title: name.trimmingCharacters(in: .whitespaces), items: items, confidence: 1) }
    private var canSave: Bool { !meal.title.isEmpty && !items.isEmpty && items.allSatisfy { $0.grams > 0 && $0.grams <= 100_000 } }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section { TextField("Name", text: $name).frame(minHeight: 56).cardRow(inset: 18) }
                    Section {
                        ForEach($items) { item in
                            AmountRow("\(item.wrappedValue.name)", grams(item)).padding(.vertical, 4).cardRow(inset: 18)
                        }
                        .onDelete { items.remove(atOffsets: $0) }
                        Button { isPicking = true } label: { ValueRow("Add food") { Icon(.plus) } }.buttonStyle(.plain).cardRow(inset: 18)
                    }
                    if !items.isEmpty {
                        Section { ValueRow("Calories") { Text(meal.total.kcal.whole).monospacedDigit() }.cardRow(inset: 18) }
                    }
                }
                .listSectionMargins(.horizontal, 20)
            }
            .font(.system(size: 17))
            .listStyle(.insetGrouped)
            .listSectionSpacing(14)
            .contentMargins(.top, 14, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(.group)
            .safeAreaBar(edge: .top, spacing: 0) {
                OwnFoodHead(title: form.entry == nil ? "New meal" : "Edit meal", canSave: canSave) { model.keepOwn(meal, as: form) }
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $isPicking) {
                FoodFinder(tab: .recent, isPicker: true) { food in
                    items += food.meal.eatenItems
                } open: { food in
                    items += food.meal.eatenItems
                    isPicking = false
                }
            }
        }
    }

    /// An amount the user typed is exact, so the range closes on it.
    private func grams(_ item: Binding<MealItem>) -> Binding<Double?> {
        Binding { item.wrappedValue.grams > 0 ? item.wrappedValue.grams : nil } set: { grams in
            guard grams != item.wrappedValue.grams else { return }
            item.wrappedValue.grams = grams ?? 0
            item.wrappedValue.gramsLow = grams ?? 0
            item.wrappedValue.gramsHigh = grams ?? 0
        }
    }
}

/// The top of both forms: close, title, and the check that saves.
private struct OwnFoodHead: View {
    let title: LocalizedStringKey
    let canSave: Bool
    let save: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack {
            RoundButton(.close) { dismiss() }
            Spacer()
            Text(title).font(.system(size: 17, weight: .semibold))
            Spacer()
            Button {
                save()
                dismiss()
            } label: {
                Icon(.check, size: 21).foregroundStyle(.onInk).frame(width: 44, height: 44)
                    .background(canSave ? Color.ink : .mid, in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .accessibilityIdentifier("saveFood")
        }
        .padding(.horizontal, 20).padding(.top, 16)
    }
}

/// A row with a number to type. It counts from the first digit, and a tap anywhere on the row starts typing.
struct AmountRow: View {
    private let title: LocalizedStringKey
    private let unit: String
    /// Asks the user to look at the number.
    private let needsCheck: Bool
    @Binding private var value: Double?
    @State private var text: String
    @FocusState private var isTyping: Bool

    init(_ title: LocalizedStringKey, _ value: Binding<Double?>, unit: String = "g", needsCheck: Bool = false) {
        self.title = title
        self.unit = unit
        self.needsCheck = needsCheck
        _value = value
        _text = State(initialValue: value.wrappedValue?.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) ?? "")
    }

    var body: some View {
        ValueRow(title) {
            HStack(spacing: 4) {
                if needsCheck {
                    Text("Check").font(.system(size: 13, weight: .semibold)).foregroundStyle(.ink)
                        .padding(.horizontal, 10).frame(height: 26).background(.track, in: .capsule)
                }
                TextField("Add", text: $text)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().foregroundStyle(.ink)
                    .frame(width: 80)
                    .focused($isTyping)
                    .onChange(of: text) { value = try? Double(text, format: .number) }
                if !unit.isEmpty { Text(unit) }
            }
            .fixedSize()
        }
        .onTapGesture { isTyping = true }
    }
}

private extension AppModel {
    /// Puts a food or meal on the user's own list, in the place of the entry it came from.
    func keepOwn(_ meal: MealAnalysis, as form: OwnFoodForm) {
        let food = SavedFood(id: form.id, meal: meal, photo: form.entry?.photo, isOwn: true)
        change { diary in
            let index = diary.about.saved.firstIndex { $0.id == food.id }
            if let index { diary.about.saved[index] = food } else { diary.about.saved.insert(food, at: 0) }
        }
    }
}
