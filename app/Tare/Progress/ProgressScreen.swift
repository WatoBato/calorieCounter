import CalorieCore
import SwiftUI

/// Calories by week and by month, and weight.
struct ProgressScreen: View {
    private enum Part { case week, month, weight }

    @Environment(AppModel.self) private var model
    @State private var part = Part.week

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Progress").titleStyle().foregroundStyle(.ink)
                PillPicker([(Part.week, "Week"), (Part.month, "Month"), (Part.weight, "Weight")], selection: $part).padding(.top, 16)
                Group {
                    switch part {
                    case .week: period(7)
                    case .month: period(35)
                    case .weight: WeightProgress()
                    }
                }
                .padding(.top, 22)
            }
            .padding(EdgeInsets(top: 11, leading: 20, bottom: 110, trailing: 20))
        }
        .scrollIndicators(.hidden)
        .background(.base)
    }

    /// The sums are done here, when the diary changes, so that panning has none to do.
    /// One more week to pan to starts the chart afresh, at its end.
    private func period(_ span: Int) -> some View {
        let log = IntakePages(model.diary, span: span, today: model.today, calendar: model.calendar)
        return PeriodView(log: log, span: span).id(log.pages.count)
    }
}

/// One line in place of a chart with nothing in it.
struct QuietLine: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View { Text(text).font(.system(size: 17)).foregroundStyle(.muted).frame(maxWidth: .infinity).frame(height: 186) }
}

#if DEBUG
#Preview { ProgressScreen().sampled() }
#endif
