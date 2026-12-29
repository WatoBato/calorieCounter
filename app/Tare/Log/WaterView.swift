import CalorieCore
import SwiftUI

/// The day's water. Each button logs a drink at once.
struct WaterView: View {
    @Environment(AppModel.self) private var model
    @State private var typed = ""
    @FocusState private var isTyping: Bool

    private var record: DayRecord { model.diary[model.shownDay] }
    private var isUs: Bool { model.settings.units == .us }
    private var unit: LocalizedStringKey { isUs ? "fl oz" : "ml" }

    /// The amount in the field, when it can be a real drink.
    private var typedMl: Double? {
        guard let amount = try? Double(typed, format: .number) else { return nil }
        let ml = isUs ? Water.ml(flOz: amount) : amount
        return ml > 0 && ml <= 10_000 ? ml : nil
    }

    var body: some View {
        NavigationStack {
            SettingsPage("Water") {
                total.padding(.bottom, 8)
                HStack(spacing: 10) { ForEach(Water.Preset.allCases) { button(ml: $0.ml) } }
                otherAmount
            }
            .toolbar {
                if !record.water.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Undo", systemImage: "arrow.uturn.backward") { model.removeLastWater(on: model.shownDay) }.tint(.ink)
                    }
                }
            }
            .closeButton { model.panel = nil }
        }
        .presentationBackground(.group)
        .presentationDetents([.height(390)])
        .animation(.snappy, value: record.water)
        .sensoryFeedback(.success, trigger: record.water.count) { old, new in new > old }
    }

    private var total: some View {
        let goal = Double(model.plan?.waterMl ?? 0)
        return HStack(spacing: 24) {
            WaterGlass(share: Water.goalShare(totalMl: record.waterMl, goalMl: goal)).frame(width: 92, height: 116)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(shown(record.waterMl)).bigNumberStyle(48).foregroundStyle(.ink).contentTransition(.numericText())
                    Text(unit)
                }
                if goal > 0 { Text("of \(shown(goal))") }
            }
            .font(.system(size: 17)).foregroundStyle(.muted)
        }
        .frame(maxWidth: .infinity)
    }

    private func button(ml: Double) -> some View {
        Button { model.log(water: ml) } label: {
            VStack(spacing: 0) {
                Text(shown(ml)).font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundStyle(.ink)
                Text(unit).smallStyle()
            }
            .frame(maxWidth: .infinity).frame(height: 76)
            .card(radius: 22)
            .contentShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(.plain)
    }

    private var otherAmount: some View {
        HStack(spacing: 8) {
            TextField("Other amount", text: $typed).keyboardType(.decimalPad).focused($isTyping)
            Text(unit).foregroundStyle(.muted)
            Button {
                if let typedMl { model.log(water: typedMl) }
                (typed, isTyping) = ("", false)
            } label: {
                Icon(.plus, size: 20).foregroundStyle(.onInk).frame(width: 40, height: 40)
                    .background(typedMl == nil ? Color.mid : .ink, in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .disabled(typedMl == nil)
        }
        .font(.system(size: 17)).foregroundStyle(.ink)
        .padding(.leading, 18).padding(.trailing, 8).frame(height: 56)
        .card(radius: 28)
    }

    private func shown(_ ml: Double) -> String { (isUs ? Water.flOz(ml: ml) : ml).whole }
}

/// A glass that is full once the day's goal is met.
private struct WaterGlass: View {
    let share: Double

    var body: some View {
        GlassShape().fill(.track)
            .overlay { Rectangle().fill(.ink).scaleEffect(y: CGFloat(min(1, share)), anchor: .bottom) }
            .clipShape(GlassShape())
    }
}

private struct GlassShape: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        let taper = rect.width * 0.12
        let corners = [
            CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX - taper, y: rect.maxY),
            CGPoint(x: rect.minX + taper, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY),
        ]
        return Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            for (index, corner) in corners.enumerated() {
                path.addArc(tangent1End: corner, tangent2End: corners[(index + 1) % corners.count], radius: 14)
            }
            path.closeSubpath()
        }
    }
}
