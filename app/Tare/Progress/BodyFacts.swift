import CalorieCore
import SwiftUI

/// The body mass index on a slider of four bands. Not under 18, where the bands for adults do not hold.
struct BodyMassCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let index {
            VStack(alignment: .leading, spacing: 14) {
                Text("Body mass index").font(.system(size: 17, weight: .semibold))
                HStack(spacing: 10) {
                    Text(index.value.formatted(.number.precision(.fractionLength(1)))).bigNumberStyle(40).contentTransition(.numericText())
                    HStack(spacing: 6) {
                        Circle().fill(index.band.color).frame(width: 9, height: 9)
                        Text(index.band.title).font(.system(size: 15, weight: .semibold))
                    }
                    .padding(.horizontal, 12).frame(height: 30).background(index.band.color.opacity(0.16), in: .capsule)
                }
                BodyMassSlider(index: index)
            }
            .foregroundStyle(.ink)
            .progressCard()
            .animation(.snappy, value: index)
        }
    }

    private var index: BodyMassIndex? {
        guard let profile = model.diary.about.profile, let kg = model.diary.weightKg,
              model.today.number - profile.birthDate.number >= 18 * 366 else { return nil }
        return BodyMassIndex(kg: kg, cm: profile.heightCm)
    }
}

/// Four bands of the same width, with a knob at the index and the limits below.
private struct BodyMassSlider: View {
    let index: BodyMassIndex

    private static let bands: [BodyMassIndex.Band] = [.underweight, .healthy, .overweight, .obese]
    /// Where the bands meet, and the ends of the slider.
    private static let limits = [15.0, 18.5, 25, 30, 40]

    /// 0 to 1 along the slider.
    private var place: Double {
        let value = min(Self.limits[4], max(Self.limits[0], index.value))
        let band = Self.limits.dropFirst().dropLast().count { $0 <= value }
        let (low, high) = (Self.limits[band], Self.limits[band + 1])
        return (Double(band) + (value - low) / (high - low)) / 4
    }

    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            HStack(spacing: 3) { ForEach(Self.bands, id: \.self) { $0.color } }
                .frame(height: 12).clipShape(.capsule).offset(y: 7)
            Circle().fill(.white).frame(width: 18, height: 18)
                .overlay { Circle().strokeBorder(index.band.color, lineWidth: 4) }
                .padding(4).background(.card, in: .circle)
                .position(x: min(width - 9, max(9, width * place)), y: 13)
            ForEach(1..<4, id: \.self) { limit in
                Text(Self.limits[limit].short).font(.system(size: 12)).monospacedDigit().foregroundStyle(.muted).fixedSize()
                    .position(x: width * Double(limit) / 4, y: 38)
            }
        }
        .frame(height: 46)
    }
}

private extension BodyMassIndex.Band {
    var title: LocalizedStringKey {
        switch self {
        case .underweight: "Underweight"
        case .healthy: "Healthy"
        case .overweight: "Overweight"
        case .obese: "Obese"
        }
    }

    var color: Color {
        switch self {
        case .underweight: .fat
        case .healthy: .good
        case .overweight: .carbs
        case .obese: .protein
        }
    }
}

/// What the weigh-ins and the food say about the burn, and the list of all weigh-ins.
struct BodyFacts: View {
    @Environment(AppModel.self) private var model
    @State private var showsWeights = false

    var body: some View {
        let history = model.diary.weightHistory
        if !history.points.isEmpty {
            RowGroup {
                if let kcal = model.diary.intake.measuredExpenditure(weights: history, today: model.today) {
                    // It can be some 250 calories off, so the last digits would mean nothing.
                    ValueRow("Measured burn") { Text("about \(((kcal / 50).rounded() * 50).whole) a day") }
                }
                Button { showsWeights = true } label: {
                    ValueRow("All weights") { Icon(.chevron, size: 16).foregroundStyle(.mid) }
                }
                .buttonStyle(.plain)
            }
            .sheet(isPresented: $showsWeights) { WeightsView() }
        }
    }
}
