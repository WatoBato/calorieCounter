import CalorieCore
import SwiftUI

/// The streak, the weight and the calories, each on a card of its own.
struct ProgressScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Progress").titleStyle().foregroundStyle(.ink).padding(.horizontal, 4).padding(.bottom, 4)
                NavigationLink(value: Route.streaks) { StreakCard() }.buttonStyle(.plain)
                CurrentWeightCard()
                CaloriesCard()
                WeightProgress()
                BodyMassCard()
                BodyFacts()
            }
            .padding(EdgeInsets(top: 11, leading: 16, bottom: 110, trailing: 16))
        }
        .scrollIndicators(.hidden)
        .background(.group)
    }
}

extension View {
    /// A card of Progress, with room around what it holds.
    func progressCard() -> some View { padding(18).frame(maxWidth: .infinity, alignment: .leading).card() }
}

/// Days logged in a row, and which days of this week are logged.
private struct StreakCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let streak = model.diary.loggingStreak(now: model.now, calendar: model.calendar)
        HStack(spacing: 10) {
            Image(systemName: "flame.fill").font(.system(size: 36))
                .foregroundStyle(LinearGradient(colors: [.flame, .carbs], startPoint: .top, endPoint: .bottom))
            VStack(alignment: .leading, spacing: 0) {
                Text(streak.current, format: .number).bigNumberStyle(30).minimumScaleFactor(0.6)
                Text("day streak").smallStyle()
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 5) { ForEach(streak.week) { mark($0) } }
        }
        .foregroundStyle(.ink)
        .progressCard()
        .contentShape(.rect(cornerRadius: 26))
    }

    private func mark(_ day: StreakTracker.WeekDay) -> some View {
        VStack(spacing: 6) {
            Text(day.day.noon(in: model.calendar).formatted(.dateTime.weekday(.narrow)))
                .font(.system(size: 12, weight: day.isToday ? .bold : .medium)).foregroundStyle(day.isToday ? Color.flame : .muted).fixedSize()
            Circle().fill(day.isLogged ? Color.flame : .track)
                .overlay { if day.isLogged || day.isFrozen { Icon(.check, size: 15).foregroundStyle(day.isLogged ? Color.white : .muted) } }
                .frame(width: 24, height: 24)
        }
    }
}

/// The newest weight, and how far it is from the start to the goal.
private struct CurrentWeightCard: View {
    @Environment(AppModel.self) private var model

    private var units: CalorieCore.Settings.Units { model.settings.units }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Current weight").font(.system(size: 15)).foregroundStyle(.muted)
                    Text(model.diary.weightKg?.asWeight(units) ?? "–").bigNumberStyle(30).contentTransition(.numericText())
                }
                Spacer(minLength: 8)
                Button {
                    // The sheet logs on the day that Today shows.
                    model.shownDay = model.today
                    model.panel = .weight
                } label: {
                    Text("Log weight").font(.system(size: 15, weight: .semibold)).foregroundStyle(.onInk)
                        .padding(.horizontal, 16).frame(height: 40).background(.ink, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
            if let goal = model.weightGoal { bar(goal) }
        }
        .foregroundStyle(.ink)
        .progressCard()
        .animation(.snappy, value: model.diary.weightKg)
    }

    @ViewBuilder private func bar(_ goal: WeightGoal) -> some View {
        Capsule().fill(.track).frame(height: 8)
            .overlay(alignment: .leading) {
                GeometryReader { space in Capsule().fill(.ink).frame(width: goal.share > 0 ? max(8, space.size.width * goal.share) : 0) }
            }
            .padding(.top, 14)
        HStack {
            Text("Start: \(Text(goal.start.asWeight(units, decimals: 0...1)).foregroundStyle(.ink).fontWeight(.semibold))")
            Spacer()
            Text("Goal: \(Text(goal.target.asWeight(units, decimals: 0...1)).foregroundStyle(.ink).fontWeight(.semibold))")
        }
        .font(.system(size: 13)).foregroundStyle(.muted).padding(.top, 8)
        // Without a date when the last four weeks do not lead to the goal.
        if goal.share < 1, let day = model.goalDay(goal) {
            Text("At this pace, you get there \(Text(model.about(day)).foregroundStyle(.ink).fontWeight(.semibold)).").smallStyle().padding(.top, 12)
        }
    }
}

struct WeightGoal {
    let start: Double
    let target: Double
    /// 0 at the start, 1 at the goal.
    let share: Double
}

extension AppModel {
    /// Nil for a plan that holds the weight steady.
    var weightGoal: WeightGoal? {
        guard let plan = diary.about.plan, plan.goal != .maintain, let target = diary.about.profile?.targetWeightKg, let kg = diary.weightKg,
              let start = diary.startKg else { return nil }
        let isThere = plan.goal == .lose ? kg <= target : kg >= target
        return WeightGoal(start: start, target: target, share: isThere ? 1 : start == target ? 0 : min(1, max(0, (kg - start) / (target - start))))
    }
}

extension AppModel {
    /// Nil when the last four weeks do not lead to the goal.
    func goalDay(_ goal: WeightGoal) -> Day? { diary.weightHistory.goalDate(goalKg: goal.target, today: today) }

    /// "in late July", or "in Jul 2028" for a day that is far off.
    func about(_ day: Day) -> String {
        let date = day.noon(in: calendar)
        if day > today.adding(300) { return String(localized: "in \(date.formatted(.dateTime.month(.abbreviated).year()))") }
        let month = date.formatted(.dateTime.month(.wide))
        switch calendar.component(.day, from: date) {
        case ...10: return String(localized: "in early \(month)")
        case ...20: return String(localized: "in mid \(month)")
        default: return String(localized: "in late \(month)")
        }
    }
}

/// Calories by day, a week or a month at a time.
private struct CaloriesCard: View {
    @Environment(AppModel.self) private var model
    @State private var span = 7

    var body: some View {
        // The sums are done here, when the diary changes, so that panning has none to do.
        let log = IntakePages(model.diary, span: span, today: model.today, calendar: model.calendar)
        VStack(alignment: .leading, spacing: 16) {
            // One more week to pan to starts the chart afresh, at its end.
            PeriodView(log: log, span: span).id([span, log.pages.count])
            PillPicker([(7, "Week"), (35, "Month")], selection: $span)
        }
        .progressCard()
    }
}

/// One line in place of a chart with nothing in it.
struct QuietLine: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View { Text(text).font(.system(size: 15)).foregroundStyle(.muted).frame(maxWidth: .infinity).frame(height: 150) }
}

#if DEBUG
#Preview { ProgressScreen().sampled() }
#endif
