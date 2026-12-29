import CalorieCore
import SwiftUI

/// Which form is open. The entry is nil for something new.
struct OwnFoodForm: Identifiable {
    let id = UUID()
    let isMeal: Bool
    let entry: SavedFood?

    init(isMeal: Bool = false) {
        self.isMeal = isMeal
        entry = nil
    }

    /// A typed food is one item with the user's own figures. All else was put together from other foods.
    init(entry: SavedFood) {
        self.entry = entry
        isMeal = entry.meal.items.map(\.source) != [.user]
    }
}

/// A food that the user types in from a label or a recipe.
struct OwnFoodView: View {
    let entry: SavedFood?
    @Environment(AppModel.self) private var model
    @State private var food: TypedFood

    init(entry: SavedFood?) {
        self.entry = entry
        _food = State(initialValue: entry.map { TypedFood($0.meal) } ?? TypedFood())
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                TextField("Name", text: $food.name).font(.system(size: 17)).padding(.horizontal, 18).frame(height: 56).card()
                RowGroup {
                    row("Serving", $food.grams)
                    row("Calories", $food.kcal, unit: "")
                    row("Protein", $food.protein)
                    row("Carbs", $food.carbs)
                    row("Fat", $food.fat)
                }
                RowGroup("Optional") {
                    row("Fiber", $food.fiber)
                    row("Sugar", $food.sugar)
                    row("Saturated fat", $food.saturatedFat)
                    row("Sodium", $food.sodium, unit: "mg")
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(.group)
        .safeAreaBar(edge: .top, spacing: 0) {
            OwnFoodHead(title: entry == nil ? "New food" : "Edit food", canSave: food.meal != nil) {
                if let meal = food.meal { model.keepOwn(meal, as: entry) }
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: Binding<Double?>, unit: String = "g") -> some View {
        ValueRow(title) { FoodAmountField(value: value, unit: unit) }
    }
}

/// Several foods under one name.
struct OwnMealView: View {
    let entry: SavedFood?
    @Environment(AppModel.self) private var model
    @State private var name: String
    @State private var items: [MealItem]
    @State private var isPicking = false

    init(entry: SavedFood?) {
        self.entry = entry
        _name = State(initialValue: entry?.meal.title ?? "")
        _items = State(initialValue: entry?.meal.items ?? [])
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
                            ValueRow("\(item.wrappedValue.name)") { FoodAmountField(value: grams(item), unit: "g") }
                                .padding(.vertical, 4)
                                .cardRow(inset: 18)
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
                OwnFoodHead(title: entry == nil ? "New meal" : "Edit meal", canSave: canSave) { model.keepOwn(meal, as: entry) }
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

/// A number to type at the end of a row.
private struct FoodAmountField: View {
    @Binding var value: Double?
    let unit: String

    var body: some View {
        HStack(spacing: 4) {
            TextField("0", value: $value, format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().foregroundStyle(.ink)
                .frame(width: 90)
            if !unit.isEmpty { Text(unit) }
        }
    }
}

private extension AppModel {
    /// Puts a food or meal on the user's own list, in the place of the entry it came from.
    func keepOwn(_ meal: MealAnalysis, as entry: SavedFood?) {
        let food = SavedFood(id: entry?.id ?? UUID(), meal: meal, photo: entry?.photo, isOwn: true)
        change { diary in
            let index = diary.about.saved.firstIndex { $0.id == food.id }
            if let index { diary.about.saved[index] = food } else { diary.about.saved.insert(food, at: 0) }
        }
    }
}
