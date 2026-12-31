import CalorieCore
import SwiftUI

/// A card of its own for each food on Today: the picture fills the left side, and the words stand beside it.
private struct MealCard<Corner: View, Details: View>: View {
    let title: String
    let photo: String?
    let origin: LoggedMeal.Origin
    @ViewBuilder let corner: Corner
    @ViewBuilder let details: Details
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            Color.track
                .overlay {
                    if let image = photo.flatMap({ model.thumbnail($0) }) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Icon(origin.icon, size: 34).foregroundStyle(.muted)
                    }
                }
                .frame(width: 112)
                .clipped()
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).font(.system(size: 17, weight: .medium)).lineLimit(2)
                    Spacer(minLength: 0)
                    corner
                }
                details
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16).padding(.vertical, 14)
        }
        .foregroundStyle(.ink)
        .frame(minHeight: 112)
        .fixedSize(horizontal: false, vertical: true)
        .background(.card)
        .clipShape(.rect(cornerRadius: 26))
        .contentShape([.interaction, .contextMenuPreview], .rect(cornerRadius: 26))
    }
}

/// A meal in the diary. Tap to open it, hold for more, swipe to delete it.
struct MealRow: View {
    let meal: LoggedMeal
    let isPaused: Bool
    @Environment(AppModel.self) private var model
    @State private var isCopying = false
    @State private var isDeleting = false
    @State private var copies = 0

    var body: some View {
        // The user's correction, until the AI has worked it in.
        let change = model.queue.meals.first { $0.id == meal.id }
        Button { model.push(.meal(meal.id)) } label: {
            MealCard(title: meal.meal.title, photo: meal.photo, origin: meal.origin) {
                Text(meal.date, format: .dateTime.hour().minute()).smallStyle().fixedSize()
            } details: {
                HStack(spacing: 8) {
                    Text("\(Text(meal.meal.total.kcal.whole).font(.system(size: 20, weight: .bold))) \(Text("calories").foregroundStyle(.muted))")
                        .font(.system(size: 15)).monospacedDigit()
                    if let change, change.problem == nil {
                        if isPaused, change.relayId == nil { Icon(.clock, size: 18) } else { TurningRing().scaleEffect(0.8) }
                    }
                }
                if let problem = change?.problem { Text(problem).smallStyle().lineLimit(2) }
                MacroLine(meal.meal.total, size: 15)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            RowAction("Log again today", .repeat) {
                model.shownDay = model.today
                model.logAgain(meal.meal, origin: meal.origin, photo: meal.photo)
                copies += 1
            }
            RowAction(model.isSaved(meal.meal) ? "Remove from Saved" : "Add to Saved", .saved) { model.toggleSaved(meal) }
            RowAction("Copy to another day", .streak) { isCopying = true }
            RowAction("Delete", .trash, role: .destructive) { isDeleting = true }
        }
        .sheet(isPresented: $isCopying) {
            DateSheet("Copy to", date: model.now, parts: .date) { date in
                model.copy(meal, to: Day(date, calendar: model.calendar))
                copies += 1
            }
        }
        .confirmationDialog("Delete this meal?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { model.delete(meal) }
        }
        .sensoryFeedback(.success, trigger: copies)
    }
}

/// A meal the AI has not counted yet. Tap for what you can do with it.
struct WaitingRow: View {
    let meal: QueuedMeal
    let isPaused: Bool
    @Environment(AppModel.self) private var model
    @State private var isDeleting = false
    /// The other meals, counted or not, once the user has gone to type this one in.
    @State private var others: Set<UUID>?

    /// A routine that has the meal in hand goes on through a pause.
    private var isWaiting: Bool { isPaused && meal.relayId == nil }

    var body: some View {
        Group {
            Menu {
                if isWaiting || meal.problem != nil, model.hasProvider { RowAction("Try again", .repeat) { model.retry() } }
                RowAction("Type it in", .pencil) {
                    others = Set(model.diary[model.shownDay].meals.map(\.id) + model.queue.meals.map(\.id))
                    model.cover = .search(.mine)
                }
                RowAction("Delete", .trash, role: .destructive) { isDeleting = true }
            } label: {
                MealCard(title: title, photo: AppModel.photoName(meal.id), origin: meal.request.photos.isEmpty ? .describe : .photo) {
                    if meal.problem == nil { state }
                } details: {
                    Text(detail).font(.system(size: 15)).foregroundStyle(.muted).lineLimit(3)
                    // Room for the button, which lies over the card so that it is not part of the menu.
                    if meal.problem != nil { mainButton.hidden() }
                }
            }
            .buttonStyle(.plain)
            .overlay(alignment: .bottomTrailing) { if meal.problem != nil { mainButton.padding(14) } }
        }
        .confirmationDialog("Delete this meal?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { model.drop(meal) }
        }
        .onChange(of: model.cover) { _, cover in
            guard cover == nil, let others else { return }
            // What was typed in takes this meal's place. Otherwise the AI would count it a second time.
            if model.diary[model.shownDay].meals.contains(where: { !others.contains($0.id) }) { model.drop(meal) }
            self.others = nil
        }
    }

    private var title: String {
        [meal.request.note, meal.request.place].first { !$0.isEmpty } ?? String(localized: "Meal")
    }

    private var detail: String {
        if let problem = meal.problem { return problem }
        guard isWaiting else { return String(localized: "Counting") }
        return model.queue.isAtLimit ? String(localized: "Waiting for your limit to reset") : String(localized: "Waiting to try again")
    }

    @ViewBuilder private var state: some View {
        if isWaiting, let until = model.queue.pausedUntil {
            let time = Date.FormatStyle.dateTime.hour().minute()
            HStack(spacing: 4) {
                Icon(.clock, size: 16).foregroundStyle(.muted)
                Text(until, format: model.calendar.isDate(until, inSameDayAs: model.now) ? time : time.weekday()).smallStyle().fixedSize()
            }
        } else {
            TurningRing()
        }
    }

    private var mainButton: some View {
        Button {
            if model.hasProvider {
                model.retry()
            } else {
                model.setUpAI()
            }
        } label: {
            Text(model.hasProvider ? "Try again" : "Set up").font(.system(size: 15, weight: .semibold)).foregroundStyle(.onInk)
                .fixedSize().padding(.horizontal, 14).frame(height: 36).background(.ink, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// A small ring that turns while the AI counts.
struct TurningRing: View {
    var body: some View {
        TimelineView(.animation) { context in
            Ring(0.3, width: 3).rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
        }
        .frame(width: 21, height: 21)
    }
}

/// A button with one of our icons, for menus.
struct RowAction: View {
    let title: LocalizedStringKey
    let icon: IconName
    var role: ButtonRole?
    let action: () -> Void

    init(_ title: LocalizedStringKey, _ icon: IconName, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) { Label(title, image: "\(icon.rawValue)Icon") }
    }
}
