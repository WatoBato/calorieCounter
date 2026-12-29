import CalorieCore
import SwiftUI

/// Big plain choices, one below the other.
struct StartChoices<Value: Hashable>: View {
    let choices: [(value: Value, title: LocalizedStringKey)]
    @Binding var selection: Value?

    var body: some View {
        VStack(spacing: 10) {
            ForEach(choices, id: \.value) { choice in
                let isChosen = choice.value == selection
                Button { selection = choice.value } label: {
                    Text(choice.title).font(.system(size: 19, weight: .semibold)).foregroundStyle(isChosen ? Color.onInk : Color.ink)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).frame(height: 66)
                        .background(isChosen ? Color.ink : Color.tile, in: .rect(cornerRadius: 22))
                        .contentShape(.rect(cornerRadius: 22))
                }
                .buttonStyle(.plain)
            }
        }
        .animation(.snappy(duration: 0.2), value: selection)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

struct StartHeightWheels: View {
    @Binding var cm: Double
    let units: CalorieCore.Settings.Units

    private var inches: Int {
        get {
            let height = BodyUnits.feetAndInches(centimeters: cm)
            return height.feet * 12 + height.inches
        }
        nonmutating set { cm = BodyUnits.centimeters(feet: 0, inches: Double(newValue)) }
    }

    var body: some View {
        HStack(spacing: 0) {
            if units == .us {
                StartWheel(range: 3...8, selection: Binding { inches / 12 } set: { inches = $0 * 12 + inches % 12 }) { Text("\($0) ft") }
                StartWheel(range: 0...11, selection: Binding { inches % 12 } set: { inches = inches / 12 * 12 + $0 }) { Text("\($0) in") }
            } else {
                StartWheel(range: 100...250, selection: Binding { Int(cm.rounded()) } set: { cm = Double($0) }) { Text("\($0) cm") }
            }
        }
    }
}

/// Whole kilograms or pounds, and tenths beside them.
struct StartWeightWheels: View {
    @Binding var kg: Double
    let units: CalorieCore.Settings.Units

    private var tenths: Int {
        get { Int(((units == .us ? BodyUnits.pounds(kilograms: kg) : kg) * 10).rounded()) }
        nonmutating set { kg = units == .us ? BodyUnits.kilograms(pounds: Double(newValue) / 10) : Double(newValue) / 10 }
    }

    var body: some View {
        HStack(spacing: 0) {
            StartWheel(range: units == .us ? 44...882 : 20...400, selection: Binding { tenths / 10 } set: { tenths = $0 * 10 + tenths % 10 }) {
                Text($0, format: .number)
            }
            .id(units)
            .frame(width: 110)
            StartWheel(range: 0...9, selection: Binding { tenths % 10 } set: { tenths = tenths / 10 * 10 + $0 }) {
                Text(verbatim: "\(Locale.current.decimalSeparator ?? ".")\($0)")
            }
            .frame(width: 80)
            Text(units == .us ? "lb" : "kg").font(.system(size: 22, weight: .semibold)).frame(width: 40)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct StartWheel: View {
    let range: ClosedRange<Int>
    @Binding var selection: Int
    let row: (Int) -> Text

    var body: some View {
        Picker(selection: $selection) { ForEach(range, id: \.self) { row($0) } } label: { EmptyView() }
            .pickerStyle(.wheel).labelsHidden()
    }
}
