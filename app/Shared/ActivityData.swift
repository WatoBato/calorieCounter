import ActivityKit
import CalorieCore
import Foundation

/// The Live Activity. It shows the same numbers as the widgets.
struct DayAttributes: ActivityAttributes {
    typealias ContentState = DaySnapshot
}

extension Day {
    /// Midnight, or the first moment of a day whose clocks skip it.
    func start(in calendar: Calendar) -> Date { calendar.startOfDay(for: noon(in: calendar)) }
}
