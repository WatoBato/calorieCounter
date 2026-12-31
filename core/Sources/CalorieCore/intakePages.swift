import Foundation

/// Calories by day for a chart that pans by week, and the numbers for each week it can rest on.
/// The days run from the first with food to today, in whole weeks that end today.
public struct IntakePages: Sendable {
    public struct Bar: Sendable {
        public let day: Day
        /// Zero when nothing was logged.
        public let kcal: Double
        /// The calories by where they come from. They add up to `kcal`, and are zero when the food says nothing of its macros.
        public let proteinKcal: Double
        public let carbsKcal: Double
        public let fatKcal: Double

        init(_ intake: IntakeHistory.Day) {
            day = intake.day
            kcal = intake.total?.kcal ?? 0
            let sum = intake.proteinKcal + intake.carbsKcal + intake.fatKcal
            let scale = sum > 0 ? kcal / sum : 0
            (proteinKcal, carbsKcal, fatKcal) = (intake.proteinKcal * scale, intake.carbsKcal * scale, intake.fatKcal * scale)
        }
    }

    /// What is in view with the chart at rest.
    public struct Page: Equatable, Sendable {
        public let first: Day
        public let last: Day
        /// From the plan of the last day with food. Nil before the user has a plan.
        public let goalKcal: Int?
        public let logged: Int
        /// Days with food, without today, which is still open. Only these count for the average and the goal.
        public let finished: Int
        public let onGoal: Int
        /// Nil when no day is finished.
        public let average: Nutrients?
    }

    /// Oldest first, and empty before the first food.
    public let bars: [Bar]
    /// One for each week that can come first in view, oldest first.
    public let pages: [Page]
    /// What the chart must have room for. A day far over the goal stops at twice the goal, so that it does not flatten the rest.
    public let highestKcal: Double

    /// `span` is how many days are in view, in whole weeks.
    public init(_ diary: Diary, span: Int, today: Day, calendar: Calendar) {
        guard let firstLogged = diary.loggedDays.min(), firstLogged <= today else {
            (bars, pages, highestKcal) = ([], [], 0)
            return
        }
        let weeks = max(span / 7, (today.number - firstLogged.number) / 7 + 1)
        let days = diary.intake.days(from: today.adding(1 - 7 * weeks), through: today)
        let onGoal = diary.daysOnGoal(calendar: calendar)
        let bars = days.map(Bar.init)
        self.bars = bars
        pages = stride(from: 0, through: days.count - span, by: 7).map { start in
            let part = days[start..<start + span]
            let logged = part.filter { ($0.total?.kcal ?? 0) > 0 }
            let finished = logged.filter { $0.day < today }
            let sum = finished.compactMap(\.total).reduce(.zero, +)
            let last = days[start + span - 1].day
            return Page(
                first: days[start].day, last: last, goalKcal: diary.plan(on: logged.last?.day ?? last)?.kcal, logged: logged.count,
                finished: finished.count, onGoal: finished.filter { onGoal.contains($0.day) }.count,
                average: finished.isEmpty ? nil : sum.scaled(by: 1 / Double(finished.count)))
        }
        let highest = bars.map(\.kcal).max() ?? 0
        highestKcal = pages.compactMap(\.goalKcal).max().map { max(Double($0), min(highest, 2 * Double($0))) } ?? highest
    }
}
