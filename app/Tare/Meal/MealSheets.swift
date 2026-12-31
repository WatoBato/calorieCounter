import CalorieCore
import SwiftUI

/// A small sheet: round close button, title, and a check mark when there is something to keep.
private struct SheetPage<Content: View>: View {
    private let title: LocalizedStringKey
    private let canSave: Bool
    private let save: (() -> Void)?
    private let content: Content
    @Environment(\.dismiss) private var dismiss

    init(_ title: LocalizedStringKey, canSave: Bool = true, save: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.canSave = canSave
        self.save = save
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content }.foregroundStyle(.ink).padding(.horizontal, 20).padding(.vertical, 14)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaBar(edge: .top) { head }
        .presentationBackground(.group)
    }

    private var head: some View {
        HStack {
            RoundButton(.close) { dismiss() }
            Spacer()
            Text(title).font(.system(size: 17, weight: .semibold))
            Spacer()
            if let save {
                Button {
                    save()
                    dismiss()
                } label: {
                    Icon(.check).foregroundStyle(.onInk).frame(width: 44, height: 44)
                        .background(canSave ? Color.ink : .mid, in: .circle).contentShape(.circle)
                }
                .buttonStyle(.plain).disabled(!canSave)
                .accessibilityIdentifier("done")
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .foregroundStyle(.ink)
        .padding(.horizontal, 20).padding(.top, 16)
    }
}

/// Tells the AI what to change: in words, or with other details than the photo was sent with.
struct ModifySheet: View {
    private let old: MealRequest
    private let send: (String, MealRequest) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var draft: MealRequest
    @State private var grams: String
    @FocusState private var focus: DetailsView.Field?

    init(request: MealRequest, send: @escaping (String, MealRequest) -> Void) {
        old = request
        self.send = send
        _draft = State(initialValue: request)
        _grams = State(initialValue: request.gramsText)
    }

    private var trimmed: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var request: MealRequest {
        var request = draft
        request.setGrams(grams)
        return request
    }

    var body: some View {
        SheetPage("Modify") {
            TextField("It was turkey, not beef", text: $words, axis: .vertical).font(.system(size: 20)).lineLimit(2...4)
                .focused($focus, equals: .note).padding(18).card().onTapGesture { focus = .note }
            DetailRows(request: $draft, grams: $grams, focus: $focus)
            WideButton("Count again") {
                send(trimmed, request)
                dismiss()
            }
            .disabled(trimmed.isEmpty && request.changedDetails(since: old).isEmpty)
        }
        .presentationDetents([.height(510), .large])
    }
}

/// One food of a meal: its name, its weight and where its numbers come from.
struct ItemSheet: View {
    private let item: MealItem
    private let save: (MealItem) -> Void
    private let delete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var weight: String

    /// Leave `delete` nil for a food that is not in the meal yet.
    init(item: MealItem, save: @escaping (MealItem) -> Void, delete: (() -> Void)?) {
        self.item = item
        self.save = save
        self.delete = delete
        _name = State(initialValue: item.name)
        _weight = State(initialValue: item.grams.short)
    }

    private var grams: Double { (try? Double(weight, format: .number)) ?? 0 }
    private var most: Double { max(200, item.grams * 2) }

    private var edited: MealItem {
        var item = item
        item.name = name.trimmingCharacters(in: .whitespaces)
        // A weight the user gives is exact, so its range goes.
        if weight != item.grams.short { (item.grams, item.gramsLow, item.gramsHigh) = (grams, grams, grams) }
        return item
    }

    var body: some View {
        SheetPage("Item", canSave: !edited.name.isEmpty && grams > 0 && grams <= 10_000, save: { save(edited) }) {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(edited.nutrients.kcal.whole).bigNumberStyle(44)
                Text("calories").font(.system(size: 17)).foregroundStyle(.muted)
                Spacer()
                MacroLine(edited.nutrients)
            }
            .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 18)
            RowGroup {
                TextField("Name", text: $name).font(.system(size: 17)).frame(minHeight: 54)
                VStack(spacing: 0) {
                    ValueRow("Weight") {
                        HStack(spacing: 4) {
                            TextField("0", text: $weight).keyboardType(.decimalPad).multilineTextAlignment(.trailing).foregroundStyle(.ink)
                                .accessibilityIdentifier("grams")
                            Text("g")
                        }
                    }
                    Slider(value: Binding { min(most, max(1, grams)) } set: { weight = $0.whole }, in: 1...most).tint(.ink).padding(.bottom, 14)
                }
            }
            RowGroup {
                SourceRow(title: Text(item.source.text), detail: item.reason.isEmpty ? nil : Text(item.reason), url: item.source.url)
                if let delete {
                    Button {
                        delete()
                        dismiss()
                    } label: {
                        ValueRow("Delete", icon: .trash) { EmptyView() }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .presentationDetents([.height(500), .large])
    }
}

/// Finds a food in the table that comes with the app.
struct AddItemSheet: View {
    let pick: (MealItem) -> Void
    @State private var query = ""
    /// Nil until something is typed and looked up.
    @State private var foods: [MealItem]?
    @FocusState private var isTyping: Bool

    var body: some View {
        SheetPage("Add item") {
            HStack(spacing: 10) {
                Icon(.search, size: 20).foregroundStyle(.muted)
                TextField("Search", text: $query).font(.system(size: 17)).autocorrectionDisabled().focused($isTyping)
            }
            .padding(.horizontal, 16).frame(height: 48).background(.track, in: .capsule)
            if let foods {
                if foods.isEmpty { Text("Nothing found").foregroundStyle(.muted).padding(.horizontal, 18) } else {
                    RowGroup {
                        ForEach(foods) { food in Button { pick(food) } label: { MealItemRow(item: food) }.buttonStyle(.plain) }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { isTyping = true }
        .task(id: query) {
            let found = await Self.find(query)
            if !Task.isCancelled { foods = query.isEmpty ? nil : found }
        }
    }

    /// Off the main thread, because the first search loads the table.
    @concurrent private static func find(_ query: String) async -> [MealItem] {
        FoodDatabase.bundled.search(typed: query, limit: 20).flatMap { FoodChoice($0).meal.items }
    }
}

/// How healthy the meal is, what is known of the place, and where the numbers come from.
struct SourcesSheet: View {
    let meal: MealAnalysis

    var body: some View {
        SheetPage("Health score and sources") {
            if let score = meal.healthScore { scoreCard(score) }
            if let research = meal.research, research.isConfirmed {
                RowGroup("Place") {
                    Text(research.summary).font(.system(size: 17)).padding(.vertical, 15)
                    ForEach(Array(research.facts.enumerated()), id: \.offset) { _, fact in
                        let url = URL(string: fact.url)
                        SourceRow(title: Text(fact.text), detail: url?.host().map { Text($0) }, url: url)
                    }
                }
            }
            RowGroup("Sources") {
                ForEach(meal.items) { SourceRow(title: Text($0.name), detail: Text($0.source.text), url: $0.source.url) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func scoreCard(_ score: HealthScore) -> some View {
        HStack(spacing: 18) {
            Ring(Double(score.value) / Double(score.outOf), width: 8) {
                Text("\(score.value)").font(.system(size: 30, weight: .bold)).monospacedDigit()
            }
            .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(score.reasons, id: \.self) { Text($0.text).font(.system(size: 15)) }
            }
            Spacer(minLength: 0)
        }
        .padding(18).card()
    }
}

/// Picks a day or a time.
struct DateSheet: View {
    private let title: LocalizedStringKey
    private let parts: DatePickerComponents
    private let save: (Date) -> Void
    @State private var date: Date

    init(_ title: LocalizedStringKey, date: Date, parts: DatePickerComponents, save: @escaping (Date) -> Void) {
        self.title = title
        self.parts = parts
        self.save = save
        _date = State(initialValue: date)
    }

    var body: some View {
        SheetPage(title, save: { save(date) }) {
            DatePicker(title, selection: $date, displayedComponents: parts).datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity)
        }
        .presentationDetents([.height(340)])
    }
}

/// A source, which opens its page when it has one.
private struct SourceRow: View {
    let title: Text
    let detail: Text?
    let url: URL?

    var body: some View {
        if let url { Link(destination: url) { row }.buttonStyle(.plain) } else { row }
    }

    private var row: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                title.font(.system(size: 17))
                detail.smallStyle()
            }
            Spacer(minLength: 0)
            if url != nil { Image(systemName: "arrow.up.right").font(.system(size: 14, weight: .medium)).foregroundStyle(.mid) }
        }
        .multilineTextAlignment(.leading).foregroundStyle(.ink)
        .padding(.vertical, 10).frame(minHeight: 54).contentShape(.rect)
    }
}

private extension NutritionSource {
    /// Where the numbers come from, in a few words.
    var text: LocalizedStringKey {
        switch self {
        case .usda(_, let name): "USDA: \(name)"
        case .published(let url): "Published on \(URL(string: url)?.host() ?? url)"
        case .barcode(let code, _): "Barcode \(code)"
        case .modelEstimate: "AI estimate"
        case .user: "Your own figures"
        }
    }

    var url: URL? {
        switch self {
        case .usda(let id, _): URL(string: "https://fdc.nal.usda.gov/food-details/\(id)/nutrients")
        case .published(let url), .barcode(_, let url): URL(string: url)
        case .modelEstimate, .user: nil
        }
    }
}
