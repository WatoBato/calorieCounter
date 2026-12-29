import CalorieCore
import SwiftUI

/// The logged days, a month at a time.
struct StreakCalendar: View {
    let months: [MonthPage]
    let logged: Set<Day>
    let onGoal: Set<Day>
    /// Missed days that did not end a streak.
    let rest: Set<Day>
    /// The first day of the month in view. Nil is the newest month.
    @State private var shown: Day?
    @Environment(AppModel.self) private var model

    private var index: Int { months.firstIndex { $0.id == shown } ?? months.count - 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                name.font(.system(size: 20, weight: .semibold))
                Spacer()
                if months.count > 1 {
                    pager(.back, to: index - 1)
                    pager(.chevron, to: index + 1)
                }
            }
            .frame(height: 44)
            .padding(.horizontal, 20)
            pages
            HStack(spacing: 24) {
                key("On goal") { Circle().fill(.ink) }
                key("Logged") { Circle().strokeBorder(.ink, lineWidth: 2) }
                if !rest.isEmpty { key("Rest day") { Circle().fill(.track) } }
            }
            .padding(.horizontal, 20).padding(.top, 12)
        }
    }

    private var name: Text {
        let date = months[index].id.noon(in: model.calendar)
        let month = Date.FormatStyle.dateTime.month(.wide)
        return Text(date, format: model.calendar.isDate(date, equalTo: model.now, toGranularity: .year) ? month : month.year())
    }

    private var pages: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(months) { month in
                    grid(month).padding(.horizontal, 20).containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $shown)
        .defaultScrollAnchor(.trailing)
        .scrollIndicators(.hidden)
        .frame(height: 46 * CGFloat(months[index].weeks))
        .animation(.snappy, value: months[index].weeks)
    }

    private func grid(_ month: MonthPage) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(0..<month.blanks, id: \.self) { _ in Color.clear.frame(height: 46) }
            ForEach(month.days, id: \.self) { day in
                cell(day, number: day.number - month.id.number + 1).frame(height: 46)
            }
        }
    }

    private func cell(_ day: Day, number: Int) -> some View {
        let isOnGoal = onGoal.contains(day)
        let isLogged = logged.contains(day)
        return Text(number, format: .number)
            .font(.system(size: 16, weight: isLogged ? .semibold : .regular))
            .foregroundStyle(isOnGoal ? Color.onInk : isLogged ? Color.ink : Color.muted)
            .frame(width: 38, height: 38)
            .background(isOnGoal ? Color.ink : rest.contains(day) ? Color.track : Color.clear, in: .circle)
            .overlay { if isLogged { Circle().strokeBorder(.ink, lineWidth: 2) } }
    }

    private func pager(_ icon: IconName, to index: Int) -> some View {
        Button { withAnimation(.snappy) { shown = months[index].id } } label: {
            Icon(icon, size: 18).frame(width: 40, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.muted)
        .disabled(!months.indices.contains(index))
    }

    private func key(_ title: LocalizedStringKey, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 7) {
            mark().frame(width: 15, height: 15)
            Text(title).font(.system(size: 15)).foregroundStyle(.muted)
        }
    }
}
