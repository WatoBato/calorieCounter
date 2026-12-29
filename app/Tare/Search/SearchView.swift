import CalorieCore
import SwiftUI

/// Finds foods and logs them. It stays open, so that several can be added.
struct SearchView: View {
    let tab: SearchTab
    @Environment(AppModel.self) private var model
    @State private var draft: Draft?

    var body: some View {
        NavigationStack {
            FoodFinder(tab: tab) { food in
                model.logAgain(food.meal, origin: food.origin, photo: food.photo)
            } open: { food in
                draft = Draft(meal: model.newMeal(food.meal, origin: food.origin, photo: food.photo))
            }
            .navigationDestination(item: $draft) { MealView(draft: $0, isNew: true) }
        }
    }
}

/// The search field with the user's foods under it, and the USDA table once they type. Search logs from it, and a new meal picks from it.
struct FoodFinder: View {
    @State var tab: SearchTab
    var isPicker = false
    /// The plus of a row.
    let add: (FoodChoice) -> Void
    /// A tap on a row.
    let open: (FoodChoice) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    /// Recent meals, or the user's foods that match. Not read from the diary at each change, so that rows stay put while foods are added.
    @State private var known: [FoodChoice] = []
    /// Nil until something is typed and looked up.
    @State private var table: [FoodChoice]?
    @State private var form: OwnFoodForm?

    private var query: String { text.trimmingCharacters(in: .whitespaces) }
    private var isSearching: Bool { !query.isEmpty }
    private var saved: [SavedFood] { model.diary.about.saved }

    private var foods: [FoodChoice] {
        if isSearching { return (known + (table ?? [])).eachTitleOnce }
        return tab == .recent ? known : saved.filter { $0.isOwn == (tab == .mine) }.map { FoodChoice($0) }
    }

    /// What to say when there is no row at all.
    private var emptyLine: LocalizedStringKey? {
        if isSearching { return isPicker && table != nil ? "Nothing found" : nil }
        return tab == .mine ? nil : "Nothing here yet"
    }

    var body: some View {
        List {
            Group {
                if tab == .mine, !isSearching { newRows }
                if !foods.isEmpty { Section { ForEach(foods) { row($0) } } }
                if isSearching, !isPicker, table != nil { askRow }
            }
            .listSectionMargins(.horizontal, 12)
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(14)
        .contentMargins(.top, 14, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .background(.base)
        .overlay { if foods.isEmpty, let emptyLine { Text(emptyLine).foregroundStyle(.muted) } }
        .safeAreaBar(edge: .top, spacing: 0) { head }
        .toolbarVisibility(.hidden, for: .navigationBar)
        .sheet(item: $form) { form in
            Group { if form.isMeal { OwnMealView(form: form) } else { OwnFoodView(form: form) } }
                // A swipe that hides the keyboard would throw away what was typed.
                .interactiveDismissDisabled()
        }
        .onAppear(perform: refresh)
        .onChange(of: text) { refresh() }
        .onChange(of: saved) { refresh() }
        .task(id: query) { await searchTable() }
    }

    private var head: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                RoundButton(.back) { dismiss() }
                field
            }
            if !isSearching { PillPicker([(.recent, "Recent"), (.saved, "Saved"), (.mine, "My foods")], selection: $tab) }
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }

    private var field: some View {
        HStack(spacing: 10) {
            Icon(.search, size: 20).foregroundStyle(.muted)
            TextField("Search", text: $text).autocorrectionDisabled().submitLabel(.search).accessibilityIdentifier("searchField")
            if !text.isEmpty {
                Button { text = "" } label: { Icon(.close, size: 18).foregroundStyle(.muted).frame(width: 28, height: 44).contentShape(.rect) }
                    .buttonStyle(.plain)
            }
        }
        .font(.system(size: 17))
        .padding(.horizontal, 16).frame(height: 48)
        .background(.track, in: .capsule)
    }

    private func row(_ food: FoodChoice) -> some View {
        let amount = [food.portion, food.meal.totalGrams.whole + " g"].compactMap { $0 }.joined(separator: ", ")
        return FoodRow(food.meal.title, detail: amount, photo: food.photo, origin: food.origin) {
            HStack(spacing: 13) {
                Text(food.meal.total.kcal.whole).font(.system(size: 17, weight: .semibold)).monospacedDigit().fixedSize()
                AddFoodButton { add(food) }
            }
        }
        .onTapGesture { open(food) }
        .swipeActions {
            if let saved = food.saved {
                Button("Delete", role: .destructive) { model.change { $0.about.saved.removeAll { $0.id == saved.id } } }.tint(.gray)
                if saved.isOwn { Button("Edit") { form = OwnFoodForm(entry: saved) }.tint(.gray) }
            }
        }
        .cardRow(inset: 8)
    }

    private var newRows: some View {
        Section {
            newRow("New food") { form = OwnFoodForm() }
            if !isPicker { newRow("New meal") { form = OwnFoodForm(isMeal: true) } }
        }
    }

    private func newRow(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) { ValueRow(title) { Icon(.plus) } }.buttonStyle(.plain).cardRow(inset: 8)
    }

    /// For things that are not in the table.
    private var askRow: some View {
        Section {
            FoodRow(String(localized: "Ask the AI"), detail: query, origin: .describe) {}
                .onTapGesture {
                    model.count(MealRequest(note: query))
                    dismiss()
                }
                .cardRow(inset: 8)
                .accessibilityIdentifier("askAI")
        }
    }

    private func refresh() {
        known = isSearching ? model.diary.foods(matching: query) : model.diary.recentMeals().map { FoodChoice($0) }
    }

    /// The first search is empty: it only loads the table.
    private func searchTable() async {
        if isSearching { try? await Task.sleep(for: .milliseconds(200)) }
        guard !Task.isCancelled else { return }
        let found = await Self.search(query)
        if !Task.isCancelled { table = isSearching ? found : nil }
    }

    @concurrent private static func search(_ query: String) async -> [FoodChoice] {
        FoodDatabase.bundled.search(typed: query, limit: 25).map { FoodChoice($0) }
    }
}

/// Adds at once, and shows a check for a moment.
private struct AddFoodButton: View {
    let action: () -> Void
    @State private var isDone = false

    var body: some View {
        Button {
            guard !isDone else { return }
            action()
            isDone = true
            Task {
                try? await Task.sleep(for: .seconds(1))
                isDone = false
            }
        } label: {
            Icon(isDone ? .check : .plus, size: 21)
                .foregroundStyle(isDone ? Color.onInk : .ink)
                .frame(width: 44, height: 44)
                .background(isDone ? Color.ink : .track, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: isDone)
        .sensoryFeedback(.success, trigger: isDone) { _, isDone in isDone }
        .accessibilityIdentifier("addFood")
    }
}

extension View {
    /// A row of a `List`, with the look of `RowGroup` and room for swipes.
    func cardRow(inset: CGFloat) -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset))
            .listRowBackground(Color.card)
            .listRowSeparatorTint(.line)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
    }
}
