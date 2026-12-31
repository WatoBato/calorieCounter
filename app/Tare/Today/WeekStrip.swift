import CalorieCore
import SwiftUI

/// Seven days up to today, each with a ring for its share of the calorie goal. Swipe for older ones.
struct WeekStrip: View {
    @Environment(AppModel.self) private var model
    /// First of the seven days on screen.
    @State private var week: Day?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(weeks, id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { index in
                            if index > 0 { Spacer(minLength: 0) }
                            dayButton(week.adding(index))
                        }
                    }
                    .padding(.horizontal, 20)
                    .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $week)
        .defaultScrollAnchor(.trailing)
        .scrollIndicators(.hidden)
        .frame(height: 54)
        // At midnight every page starts a day later, also when an older day is shown.
        .onChange(of: [model.shownDay, model.today]) { withAnimation(.snappy) { week = weekStart(model.shownDay) } }
        .sensoryFeedback(.selection, trigger: model.shownDay)
    }

    /// Back to the first day in the diary, and at least four weeks, to log what was forgotten.
    private var weeks: [Day] {
        let first = min(model.diary.days.keys.min() ?? model.today, model.today.adding(-28))
        return stride(from: weekStart(first).number, through: weekStart(model.today).number, by: 7).map { Day(number: $0) }
    }

    private func weekStart(_ day: Day) -> Day { day.adding(-6 + (model.today.number - day.number) % 7) }

    private func dayButton(_ day: Day) -> some View {
        let date = day.noon(in: model.calendar)
        let isShown = day == model.shownDay
        return Button { model.shownDay = day } label: {
            VStack(spacing: 4) {
                Text(date, format: .dateTime.weekday(.narrow))
                    .font(.system(size: 12, weight: isShown ? .bold : .medium)).foregroundStyle(isShown ? Color.ink : .muted).frame(height: 16)
                Ring(model.diary.budget(on: day, calendar: model.calendar)?.calories.fraction ?? 0, width: 3) {
                    Text(model.calendar.component(.day, from: date), format: .number).font(.system(size: 13, weight: isShown ? .bold : .medium))
                }
                .frame(width: 34, height: 34)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
