import CalorieCore
import SwiftUI

/// A meal in the diary, by id. Goes back when it is gone.
struct MealScreen: View {
    let id: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let meal = model.diary.meal(id) {
            MealView(draft: Draft(meal: meal), isNew: false)
        } else {
            // A real view, because an empty one would never appear.
            Color.base.ignoresSafeArea().onAppear { dismiss() }
        }
    }
}

/// The small sheets of a meal.
enum MealPanel: Identifiable {
    /// Holds the AI's question when the user is answering it.
    case modify(question: String?)
    case item(MealItem)
    case addItem, sources, copy, time

    var id: String { String(describing: self) }
}

/// A meal before or after logging: photo, calories, range, items and label.
struct MealView: View {
    /// The meal until the diary has it. Not a `Draft`: those are equal when their ids are, and then SwiftUI would skip every edit.
    @State private var draft: LoggedMeal
    private let picture: Data?
    private let isNew: Bool
    @Environment(AppModel.self) private var model
    @State private var photo: UIImage?
    @State private var showsLabel = false
    @State private var panel: MealPanel?
    @State private var needsAI = false
    @State private var asksToDelete = false
    /// Counts what was logged from here, for the haptic.
    @State private var logged = 0

    init(draft: Draft, isNew: Bool) {
        _draft = State(initialValue: draft.meal)
        picture = draft.photo
        self.isNew = isNew
    }

    /// The diary's own copy once there is one, so that a new answer from the AI shows by itself.
    private var meal: LoggedMeal { model.diary.meal(draft.id) ?? draft }
    private var label: MealLabel { MealLabel(meal.meal, units: model.settings.units) }
    private var banner: UIImage? { showsLabel ? nil : photo }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let banner { MealBanner(photo: banner) }
                VStack(spacing: 0) {
                    PillPicker([(false, "Summary"), (true, "Label")], selection: $showsLabel)
                    if showsLabel {
                        LabelPanel(label: label).padding(.top, 20)
                    } else {
                        MealSummary(meal: meal, edit: edit, open: open).padding(.top, 18)
                    }
                }
                .padding(EdgeInsets(top: banner == nil ? 8 : 18, leading: 20, bottom: 24, trailing: 20))
                .background(.base, in: .rect(topLeadingRadius: 34, topTrailingRadius: 34))
                .padding(.top, banner == nil ? 0 : -38)
            }
        }
        .ignoresSafeArea(edges: banner == nil ? [] : .top)
        .safeAreaBar(edge: .bottom) { bar }
        .background(.base)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: label, message: Text(label.facts.plainText), preview: SharePreview(meal.meal.title, image: label)) {
                    Icon(.share, size: 21)
                }
            }
        }
        .sheet(item: $panel) { sheet($0) }
        .onAppear { photo = picture.flatMap { UIImage(data: $0) } ?? meal.photo.flatMap { model.photo($0) } }
        .sensoryFeedback(.success, trigger: logged)
    }

    // MARK: The bar

    private var bar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                WideButton("Modify", isMain: false) { open(.modify(question: nil)) }
                    .frame(maxWidth: isNew ? 121 : .infinity).disabled(model.isBeingModified(meal))
                if isNew { WideButton("Save", action: save).accessibilityIdentifier("save") } else { more }
            }
        }
        .padding(.horizontal, 20)
        .alert("Set up AI first", isPresented: $needsAI) {
            Button("Set up") { model.setUpAI() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can also tap an item to change it.")
        }
    }

    private var more: some View {
        Menu {
            RowAction(model.isSaved(meal.meal) ? "Remove from Saved" : "Add to Saved", .saved) { model.toggleSaved(meal) }
            RowAction("Copy to another day", .streak) { panel = .copy }
            RowAction("Change time", .clock) { panel = .time }
            RowAction("Delete", .trash, role: .destructive) { asksToDelete = true }
        } label: {
            Icon(.more).foregroundStyle(.ink).frame(width: 56, height: 56).contentShape(.circle)
        }
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityIdentifier("more")
        .confirmationDialog("Delete this meal?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { model.delete(meal) }
        }
    }

    // MARK: Changes

    private func edit(_ change: (inout LoggedMeal) -> Void) {
        var meal = meal
        change(&meal)
        if isNew { draft = meal } else { model.log(meal) }
    }

    /// Without AI, Modify opens the one item, or says what is missing.
    private func open(_ next: MealPanel) {
        guard case .modify = next, !model.hasProvider else {
            panel = next
            return
        }
        if let item = meal.meal.items.first, meal.meal.items.count == 1 { panel = .item(item) } else { needsAI = true }
    }

    private var isLogged: Bool { model.diary.meal(draft.id) != nil }

    /// Adds the new meal to the diary and closes the cover that holds this screen. A meal that could not be saved stays open.
    private func save() {
        model.log(draft, photo: picture)
        guard isLogged else { return }
        logged += 1
        model.cover = nil
    }

    private func send(_ words: String) {
        if isNew { save() }
        if isLogged { model.modify(meal, words: words) }
    }

    private func put(_ item: MealItem) {
        edit { meal in
            let index = meal.meal.items.firstIndex { $0.id == item.id }
            if let index { meal.meal.items[index] = item } else { meal.meal.items.append(item) }
        }
    }

    // MARK: Sheets

    @ViewBuilder private func sheet(_ panel: MealPanel) -> some View {
        switch panel {
        case .modify(let question): ModifySheet(question: question, send: send)
        case .item(let item):
            let isListed = meal.meal.items.contains { $0.id == item.id }
            ItemSheet(item: item, save: put, delete: isListed ? { edit { $0.meal.items.removeAll { $0.id == item.id } } } : nil)
        case .addItem: AddItemSheet { self.panel = .item($0) }
        case .sources: SourcesSheet(meal: meal.meal)
        case .copy:
            DateSheet("Copy to", date: model.now, parts: .date) { date in
                model.copy(meal, to: Day(date, calendar: model.calendar))
                logged += 1
            }
        case .time: DateSheet("Time", date: meal.date, parts: .hourAndMinute) { date in edit { $0.date = date } }
        }
    }
}

/// The photo behind the top of the sheet. It grows when the page is pulled down.
private struct MealBanner: View {
    let photo: UIImage

    var body: some View {
        Color.clear.frame(height: 270)
            .overlay { Image(uiImage: photo).resizable().scaledToFill() }
            .clipped()
            .visualEffect { content, geometry in
                content.scaleEffect(1 + max(0, geometry.frame(in: .scrollView).minY) / 270, anchor: .bottom)
            }
    }
}

extension AppModel {
    /// Closes the cover and opens the page where the AI is set up.
    func setUpAI() {
        cover = nil
        path[.you] = [.provider]
        tab = .you
    }
}
