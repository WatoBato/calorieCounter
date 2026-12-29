import CalorieCore
import SwiftUI

struct StreaksView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let logging = model.diary.loggingStreak(now: model.now, calendar: model.calendar)
        let goal = model.diary.goalStreak(now: model.now, calendar: model.calendar)
        let logged = model.diary.loggedDays
        let milestones = model.milestones
        let reached = milestones.count { model.isReached($0) }
        ScrollView {
            VStack(spacing: 32) {
                HStack(spacing: 0) {
                    ring(.streak, "Logging", logging)
                    ring(.target, "On goal", goal)
                }
                .padding(.horizontal, 20)
                StreakCalendar(
                    months: MonthPage.all(from: logged.min() ?? model.today, through: model.today, calendar: model.calendar),
                    logged: logged, onGoal: model.diary.daysOnGoal(calendar: model.calendar), rest: logging.frozenDays.union(goal.frozenDays))
                LinkRow("Milestones", value: String(localized: "\(reached) of \(milestones.count)"), to: .milestones)
                    .padding(.horizontal, 18)
                    .background(.tile, in: .rect(cornerRadius: 26))
                    .padding(.horizontal, 20)
            }
            .padding(.vertical, 20)
        }
        .foregroundStyle(.ink)
        .background(.base)
        .navigationTitle("Streaks")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The days in a row, in a ring that fills with this week's days.
    private func ring(_ icon: IconName, _ title: LocalizedStringKey, _ streak: StreakTracker) -> some View {
        VStack(spacing: 0) {
            Ring(Double(streak.week.count(where: \.isLogged)) / 7, width: 11) {
                VStack(spacing: 0) {
                    Icon(icon, size: 24)
                    Text(streak.current, format: .number).bigNumberStyle(46).lineLimit(1).minimumScaleFactor(0.6).frame(width: 108, height: 48)
                }
            }
            .frame(width: 146, height: 146)
            Text(title).font(.system(size: 17, weight: .semibold)).padding(.top, 12)
            Text("Best \(streak.longest)").smallStyle()
        }
        .frame(maxWidth: .infinity)
    }
}
