import CalorieCore
import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model
    /// Set when the queue's pause runs out while Today is open.
    @State private var pauseIsOver = false

    private var record: DayRecord { model.diary[model.shownDay] }
    private var isPaused: Bool { !pauseIsOver && model.queue.pausedUntil.map { $0 > model.now } ?? false }

    var body: some View {
        // A list, for its swipe to delete. Its rows look like cards on the page.
        List {
            Group {
                HStack {
                    model.title(of: model.shownDay).titleStyle(28).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 12)
                    StreakPill()
                }
                .padding(.horizontal, 8)
                WeekStrip().padding(.horizontal, -12)
                CaloriesCard()
                MacroCards()
                meals
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .listRowSpacing(10)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
        .contentMargins(.bottom, 110, for: .scrollContent)
        .foregroundStyle(.ink)
        .animation(.snappy, value: record)
        .animation(.snappy, value: model.queue.meals.count)
        .background(.group)
        .overlay(alignment: .top) { MilestoneToast() }
        .task(id: model.queue.pausedUntil) { await waitOutPause() }
    }

    @ViewBuilder private var meals: some View {
        let waiting = Array(model.waiting(on: model.shownDay).reversed())
        let logged = Array(record.meals.reversed())
        if !waiting.isEmpty || !logged.isEmpty {
            ForEach(waiting) { meal in
                WaitingRow(meal: meal, isPaused: isPaused).swipeActions { deleteButton { model.drop(meal) } }
            }
            ForEach(logged) { meal in
                MealRow(meal: meal, isPaused: isPaused).swipeActions { deleteButton { model.delete(meal) } }
            }
        } else {
            Text("Nothing logged yet").font(.system(size: 15)).foregroundStyle(.muted).frame(maxWidth: .infinity).padding(.top, 28)
        }
    }

    private func deleteButton(_ action: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: action) { Label("Delete", image: "trashIcon") }
    }

    private func waitOutPause() async {
        pauseIsOver = false
        guard let until = model.queue.pausedUntil else { return }
        try? await Task.sleep(for: .seconds(until.timeIntervalSince(model.now)))
        guard !Task.isCancelled else { return }
        pauseIsOver = true
        model.run()
    }
}

extension AppModel {
    /// Opens a screen on the tab in view. In a list, a `NavigationLink` would add an arrow to the row.
    func push(_ route: Route) { path[tab, default: []].append(route) }

    /// "Today", "Yesterday" or the date.
    func title(of day: Day) -> Text {
        switch today.number - day.number {
        case 0: Text("Today")
        case 1: Text("Yesterday")
        default: Text(day.noon(in: calendar), format: .dateTime.month(.abbreviated).day())
        }
    }
}

/// Days logged in a row, and days on goal in a row.
private struct StreakPill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.push(.streaks) } label: {
            HStack(spacing: 7) {
                Icon(.streak, size: 18)
                Text(model.diary.loggingStreak(now: model.now, calendar: model.calendar).current, format: .number)
                Icon(.target, size: 18).padding(.leading, 10)
                Text(model.diary.goalStreak(now: model.now, calendar: model.calendar).current, format: .number)
            }
            .font(.system(size: 15, weight: .semibold)).monospacedDigit()
            .padding(.leading, 13).padding(.trailing, 16)
            .frame(height: 38).contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// The calories left beside their ring. Tap for the calories eaten out of the goal, and again for what is left.
private struct CaloriesCard: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showsEaten") private var showsEaten = false

    var body: some View {
        let budget = model.diary.budget(on: model.shownDay, calendar: model.calendar)
        let eaten = model.diary[model.shownDay].total.kcal
        // Without a goal there is nothing left to count down.
        let left = showsEaten ? nil : budget
        Button { withAnimation(.snappy) { showsEaten.toggle() } } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text((left.map { Double(abs($0.caloriesLeft)) } ?? eaten).whole).bigNumberStyle(48).contentTransition(.numericText())
                        if left == nil, let budget { Text("/ \(budget.calories.goal.whole)").font(.system(size: 20, weight: .medium)).foregroundStyle(.muted) }
                    }
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    HStack(spacing: 5) {
                        Text(words(left?.balance)).contentTransition(.interpolate)
                        if budget != nil { Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)) }
                    }
                    .font(.system(size: 15)).foregroundStyle(.muted)
                }
                Spacer(minLength: 0)
                Ring(budget?.calories.fraction ?? 0, width: 10) { Icon(.burn, size: 30) }.frame(width: 108, height: 108)
            }
            .padding(.leading, 20).padding(.trailing, 18).padding(.vertical, 16)
            .card()
            .contentShape(.rect(cornerRadius: 26))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: showsEaten)
        .accessibilityIdentifier("calories")
    }

    private func words(_ balance: DayBudget.Balance?) -> LocalizedStringKey {
        switch balance {
        case .under, .met: "calories left"
        case .over: "calories over"
        case nil: "calories eaten"
        }
    }
}

/// Protein, carbs and fat, each in a box of its own. They open the rest of the day.
private struct MacroCards: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let budget = model.diary.budget(on: model.shownDay, calendar: model.calendar)
        let total = model.diary[model.shownDay].total
        Button { model.push(.day(model.shownDay)) } label: {
            HStack(spacing: 10) {
                box("Protein", .protein, total.protein, budget?.protein)
                box("Carbs", .carbs, total.carbs, budget?.carbs)
                box("Fat", .fat, total.fat, budget?.fat)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("macros")
    }

    private func box(_ title: LocalizedStringKey, _ icon: IconName, _ eaten: Double, _ progress: DayBudget.Progress?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(eaten.whole).font(.system(size: 20, weight: .bold)).contentTransition(.numericText())
                if let progress { Text("/ \(progress.goal.whole) g").smallStyle() } else { Text("g").smallStyle() }
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(title).smallStyle()
            Ring(progress?.fraction ?? 0, width: 6, color: icon.color) { Icon(icon, size: 23).foregroundStyle(icon.color) }
                .frame(width: 62, height: 62).frame(maxWidth: .infinity).padding(.top, 10)
        }
        .padding(14)
        .card(radius: 22)
        .contentShape(.rect(cornerRadius: 22))
    }
}
