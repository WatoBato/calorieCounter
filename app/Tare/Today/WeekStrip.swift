import CalorieCore
import SwiftUI

/// One week of days, each with a ring for its share of the calorie goal. Swipe for older weeks.
struct WeekStrip: View {
    @Environment(AppModel.self) private var model
    /// First day of the week on screen.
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
        .frame(height: 62)
        .onChange(of: model.shownDay) { _, day in withAnimation(.snappy) { week = weekStart(day) } }
        .sensoryFeedback(.selection, trigger: model.shownDay)
    }

    /// Back to the first day in the diary, and at least four weeks, to log what was forgotten.
    private var weeks: [Day] {
        let first = min(model.diary.days.keys.min() ?? model.today, model.today.adding(-28))
        return stride(from: weekStart(first).number, through: weekStart(model.today).number, by: 7).map { Day(number: $0) }
    }

    private func weekStart(_ day: Day) -> Day {
        let weekday = model.calendar.component(.weekday, from: day.noon(in: model.calendar))
        return day.adding(-((weekday - model.calendar.firstWeekday + 7) % 7))
    }

    @ViewBuilder private func dayButton(_ day: Day) -> some View {
        if day > model.today {
            Color.clear.frame(width: 40)
        } else {
            let date = day.noon(in: model.calendar)
            let isShown = day == model.shownDay
            Button { model.shownDay = day } label: {
                VStack(spacing: 6) {
                    Text(date, format: .dateTime.weekday(.narrow))
                        .font(.system(size: 13, weight: isShown ? .bold : .medium)).foregroundStyle(isShown ? Color.ink : .muted).frame(height: 16)
                    Ring(model.diary.budget(on: day, calendar: model.calendar)?.calories.fraction ?? 0, width: 3) {
                        Text(model.calendar.component(.day, from: date), format: .number).font(.system(size: 15, weight: isShown ? .bold : .medium))
                    }
                    .frame(width: 40, height: 40)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}
