import CalorieCore
import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model
    /// Set when the queue's pause runs out while Today is open.
    @State private var pauseIsOver = false

    private var record: DayRecord { model.diary[model.shownDay] }
    private var isPaused: Bool { !pauseIsOver && model.queue.pausedUntil.map { $0 > model.now } ?? false }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    model.title(of: model.shownDay).titleStyle(28).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 12)
                    StreakPill()
                }
                .padding(.horizontal, 20)
                WeekStrip()
                VStack(spacing: 10) {
                    NavigationLink(value: Route.day(model.shownDay)) { DayCard() }.buttonStyle(.plain)
                    meals
                }
                .padding(.horizontal, 12)
            }
            .foregroundStyle(.ink)
            .padding(.top, 8).padding(.bottom, 110)
            .animation(.snappy, value: record)
            .animation(.snappy, value: model.queue.meals.count)
        }
        .background(.group)
        .overlay(alignment: .top) { MilestoneToast() }
        .task(id: model.queue.pausedUntil) { await waitOutPause() }
    }

    @ViewBuilder private var meals: some View {
        let waiting = Array(model.waiting(on: model.shownDay).reversed())
        let logged = Array(record.meals.reversed())
        if !waiting.isEmpty || !logged.isEmpty {
            ForEach(waiting) { WaitingRow(meal: $0, isPaused: isPaused) }
            ForEach(logged) { MealRow(meal: $0, isPaused: isPaused) }
        } else {
            Text("Nothing logged yet").font(.system(size: 15)).foregroundStyle(.muted).padding(.top, 28)
        }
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
        NavigationLink(value: Route.streaks) {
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

/// The big ring with the calories left, and the three macros.
private struct DayCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let budget = model.diary.budget(on: model.shownDay, calendar: model.calendar)
        let total = model.diary[model.shownDay].total
        VStack(spacing: 16) {
            Ring(budget?.calories.fraction ?? 0, width: 12) {
                VStack(spacing: 0) {
                    Text((budget.map { Double(abs($0.caloriesLeft)) } ?? total.kcal).whole)
                        .bigNumberStyle(44).lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                    Text(words(budget?.balance)).smallStyle()
                }
                .padding(.horizontal, 18)
            }
            .frame(width: 156, height: 156)
            HStack(spacing: 0) {
                macro("Protein", .protein, total.protein, budget?.protein)
                macro("Carbs", .carbs, total.carbs, budget?.carbs)
                macro("Fat", .fat, total.fat, budget?.fat)
            }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .card()
        .contentShape(.rect(cornerRadius: 26))
    }

    private func words(_ balance: DayBudget.Balance?) -> LocalizedStringKey {
        switch balance {
        case .under, .met: "calories left"
        case .over: "calories over"
        case nil: "calories eaten"
        }
    }

    private func macro(_ title: LocalizedStringKey, _ icon: IconName, _ eaten: Double, _ progress: DayBudget.Progress?) -> some View {
        VStack(spacing: 6) {
            Ring(progress?.fraction ?? 0, width: 5.5, color: icon.color) { Icon(icon, size: 21).foregroundStyle(icon.color) }.frame(width: 56, height: 56)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(eaten.whole).font(.system(size: 15, weight: .semibold)).contentTransition(.numericText())
                    if let progress { Text("/ \(progress.goal.whole) g").smallStyle() } else { Text("g").smallStyle() }
                }
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                Text(title).smallStyle()
            }
        }
        .frame(maxWidth: .infinity)
    }
}
