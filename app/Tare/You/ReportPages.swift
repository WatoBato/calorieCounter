import CalorieCore
import SwiftUI

/// The report on paper: black on white, with the averages first and then a line for each day.
struct ReportPages {
    let report: DiaryReport
    let units: CalorieCore.Settings.Units
    let goalKg: Double?
    let calendar: Calendar

    /// Letter or A4, in points.
    private var paper: CGSize { units == .us ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842) }

    /// The first page gives room to the averages.
    private var pages: [ArraySlice<DiaryReport.Row>] {
        let rows = report.rows[...]
        let first = Int((paper.height - 460) / ReportPage.rowHeight)
        let next = Int((paper.height - 150) / ReportPage.rowHeight)
        return [rows.prefix(first)] + stride(from: first, to: rows.count, by: next).map { rows[$0..<min($0 + next, rows.count)] }
    }

    func write(to file: URL) throws {
        var box = CGRect(origin: .zero, size: paper)
        guard let pdf = CGContext(file as CFURL, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
        let pages = pages
        for (index, rows) in pages.enumerated() {
            let page = ReportPage(
                report: report, units: units, goalKg: goalKg, calendar: calendar, rows: rows, number: index + 1, count: pages.count)
            pdf.beginPDFPage(nil)
            ImageRenderer(content: page.frame(width: paper.width, height: paper.height)).render { _, draw in draw(pdf) }
            pdf.endPDFPage()
        }
        pdf.closePDF()
    }
}

private struct ReportPage: View {
    static let rowHeight = 16.0

    let report: DiaryReport
    let units: CalorieCore.Settings.Units
    let goalKg: Double?
    let calendar: Calendar
    let rows: ArraySlice<DiaryReport.Row>
    let number: Int
    let count: Int

    private var isMetric: Bool { units == .metric }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if number == 1 {
                heading
                facts.padding(.vertical, 22)
                averages.padding(.bottom, 26)
            }
            dayHeadings
            ForEach(rows) { row in day(row) }
            Spacer(minLength: 0)
            HStack {
                Text("Food amounts are estimates. Averages leave out days with nothing logged.")
                Spacer()
                Text("\(number) of \(count)")
            }
            .font(.system(size: 8))
        }
        .font(.system(size: 10)).monospacedDigit().lineLimit(1)
        .foregroundStyle(Color.black)
        .padding(48)
        .background(Color.white)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Food diary").font(.system(size: 24, weight: .bold))
            Text("\(date(report.first)) to \(date(report.last))").font(.system(size: 12))
        }
    }

    private var facts: some View {
        HStack(alignment: .top, spacing: 0) {
            fact(String(localized: "\(report.daysLogged) of \(report.last.number - report.first.number + 1)"), "days logged")
            fact("\(report.daysOnGoal)", "days on goal")
            if report.weights.count > 1 { fact(report.weights[0].kg.asWeight(units), "first weight") }
            if let last = report.weights.last { fact(last.kg.asWeight(units), "last weight") }
            if let goalKg { fact(goalKg.asWeight(units), "goal weight") }
        }
    }

    private func fact(_ value: String, _ title: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 15, weight: .semibold))
            Text(title)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var averages: some View {
        let (eaten, goal) = (report.eaten, report.goal)
        return VStack(spacing: 0) {
            line("", [String(localized: "Average"), String(localized: "Goal")], isHeading: true)
            line("Calories", [whole(eaten?.kcal), whole(goal?.kcal)])
            line("Protein, g", [whole(eaten?.protein), whole(goal?.protein)])
            line("Carbs, g", [whole(eaten?.carbs), whole(goal?.carbs)])
            line("Fat, g", [whole(eaten?.fat), whole(goal?.fat)])
            line("Fiber, g", [detail(.fiber, eaten?.fiber), whole(goal?.fiber)])
            line("Sugar, g", [detail(.sugar, eaten?.sugar), limit(goal?.sugar)])
            line("Sodium, mg", [detail(.sodium, eaten?.sodium), limit(goal?.sodium)])
            line(isMetric ? "Water, ml" : "Water, fl oz", [whole(report.waterMl.map(water)), whole(report.waterGoalMl.map(water))])
        }
    }

    private var dayHeadings: some View {
        line(
            "", [
                String(localized: "Calories"), String(localized: "Protein, g"), String(localized: "Carbs, g"), String(localized: "Fat, g"),
                isMetric ? String(localized: "Water, ml") : String(localized: "Water, fl oz"),
                isMetric ? String(localized: "Weight, kg") : String(localized: "Weight, lb"),
            ], isHeading: true)
    }

    private func day(_ row: DiaryReport.Row) -> some View {
        let eaten = row.eaten
        let weight = row.kg.map { (isMetric ? $0 : BodyUnits.pounds(kilograms: $0)).formatted(.number.precision(.fractionLength(1))) }
        return line("\(date(row.day))", [
            whole(eaten?.kcal), whole(eaten?.protein), whole(eaten?.carbs), whole(eaten?.fat), whole(row.waterMl > 0 ? water(row.waterMl) : nil),
            weight ?? "",
        ])
    }

    private func line(_ title: LocalizedStringKey, _ values: [String], isHeading: Bool = false) -> some View {
        HStack(spacing: 0) {
            Text(title).frame(width: 110, alignment: .leading)
            ForEach(values.indices, id: \.self) { Text(values[$0]).frame(maxWidth: .infinity, alignment: .trailing) }
        }
        .fontWeight(isHeading ? .semibold : .regular)
        .frame(height: Self.rowHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(isHeading ? 1 : 0.15)).frame(height: 0.5) }
    }

    private func water(_ ml: Double) -> Double { isMetric ? ml : Water.flOz(ml: ml) }
    private func whole(_ number: Double?) -> String { number?.whole ?? "" }
    private func limit(_ number: Double?) -> String { number.map { String(localized: "under \($0.whole)") } ?? "" }

    /// Foods don't all say how much of this they hold. Then the sum is only a lower limit.
    private func detail(_ detail: Nutrients.Detail, _ number: Double?) -> String {
        guard let number else { return "" }
        return report.eaten?.partial.contains(detail) == true ? String(localized: "at least \(number.whole)") : number.whole
    }

    private func date(_ day: Day) -> String { day.noon(in: calendar).formatted(.dateTime.day().month(.abbreviated).year()) }
}
