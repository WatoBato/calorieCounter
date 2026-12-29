import CalorieCore
import SwiftUI
import UniformTypeIdentifiers

/// The nutrition label of a meal. Shared, it is a picture, drawn only then.
nonisolated struct MealLabel: Transferable {
    let facts: NutritionLabel
    /// The US label, or the EU table per 100 g.
    let isUS: Bool

    @MainActor init(_ meal: MealAnalysis, units: CalorieCore.Settings.Units) {
        isUS = units == .us || Locale.current.measurementSystem == .us
        facts = isUS ? .us(meal.total, servingText: "\(meal.totalGrams.whole)g") : .eu(meal.total, grams: meal.totalGrams)
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { label in await label.picture }
    }

    @MainActor private var picture: Data {
        let renderer = ImageRenderer(content: LabelPanel(label: self).frame(width: 350).padding(16).background(.white))
        renderer.scale = 3
        return renderer.uiImage?.pngData() ?? Data()
    }
}

/// A nutrition label as it is printed: black on white in dark mode too.
struct LabelPanel: View {
    let label: MealLabel

    var body: some View {
        let unknown = label.facts.rows.filter { !$0.isKnown }.map(\.name)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(label.facts.rows.filter(\.isKnown)) { line($0) }
            if !unknown.isEmpty { Text("Not known: \(unknown.joined(separator: ", "))").font(helvetica(11)).padding(.top, 4) }
        }
        .foregroundStyle(.black)
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 10, trailing: 12))
        .background(.white)
        .border(.black, width: 1.5)
    }

    @ViewBuilder private func line(_ row: NutritionLabel.Row) -> some View {
        let amount = row.amountText ?? ""
        switch row.kind {
        case .title:
            Text(row.name).font(helvetica(37, isBold: true)).tracking(-0.4)
        case .servings, .servingSize:
            bar(1)
            HStack {
                Text(row.name)
                Spacer(minLength: 8)
                Text(amount)
            }
            .font(helvetica(15, isBold: true)).padding(.vertical, 6)
        case .amountHeading:
            if !label.isUS { heading(row.name, under: 9) }
        case .percentHeading:
            heading(row.name, under: 5)
        case .calories where label.isUS:
            bar(9)
            HStack(alignment: .lastTextBaseline) {
                Text(row.name).font(helvetica(26, isBold: true))
                Spacer(minLength: 8)
                Text(amount).font(helvetica(38, isBold: true))
            }
        case .calories, .nutrient, .vitaminOrMineral:
            bar(row.id == firstMineral ? 9 : 1)
            HStack(spacing: 4) {
                Text(row.name).font(helvetica(15, isBold: row.isBold))
                if label.isUS { Text(amount) }
                Spacer(minLength: 8)
                if !label.isUS { Text(amount) } else if let percent = row.percentDailyValue { Text("\(percent)%").font(helvetica(15, isBold: true)) }
            }
            .font(helvetica(15)).padding(.vertical, 5.5).padding(.leading, CGFloat(row.indent) * 16)
        case .footnote:
            bar(9)
            Text(row.name).font(helvetica(11)).padding(.top, 5)
        }
    }

    private var firstMineral: String? { label.facts.rows.first { $0.kind == .vitaminOrMineral && $0.isKnown }?.id }

    private func bar(_ height: CGFloat) -> some View { Rectangle().fill(.black).frame(height: height) }

    @ViewBuilder private func heading(_ text: String, under height: CGFloat) -> some View {
        bar(height)
        Text(text).font(helvetica(13, isBold: true)).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func helvetica(_ size: CGFloat, isBold: Bool = false) -> Font { .custom(isBold ? "Helvetica-Bold" : "Helvetica", fixedSize: size) }
}
