import CalorieCore
import SwiftUI

// Rows and controls that the settings screens share.

/// A pushed screen of cards on grey. Give it `save` once there is something to save, and it shows the check mark.
struct SettingsPage<Content: View>: View {
    let title: LocalizedStringKey
    var save: (() -> Void)?
    let content: Content

    init(_ title: LocalizedStringKey, save: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.save = save
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) { content }.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(.group)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let save {
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) { Icon(.check, size: 20).foregroundStyle(.onInk) }
                        .buttonStyle(.glassProminent).tint(.ink)
                        .accessibilityIdentifier("save")
                }
            }
        }
    }
}

/// A row with a switch. The system's switch has a white knob, which would not show on the white of dark mode.
struct SwitchRow: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool
    @Environment(\.colorScheme) private var scheme

    init(_ title: LocalizedStringKey, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        Button { isOn.toggle() } label: {
            ValueRow(title) {
                Capsule().fill(isOn ? Color.ink : .mid.opacity(0.6))
                    .frame(width: 62, height: 28)
                    .overlay(alignment: isOn ? .trailing : .leading) { Capsule().fill(knob).frame(width: 37, height: 24).padding(2) }
            }
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: isOn)
        .sensoryFeedback(.selection, trigger: isOn)
    }

    private var knob: Color { isOn ? .card : scheme == .dark ? .muted : .white }
}

/// A switch that asks iOS first, and goes back with a word on what to do when the answer is no.
struct AskingSwitchRow: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool
    let refusal: LocalizedStringResource
    let ask: () async -> Bool
    @State private var isAsking = false
    @Environment(AppModel.self) private var model

    init(_ title: LocalizedStringKey, isOn: Binding<Bool>, refusal: LocalizedStringResource, ask: @escaping () async -> Bool) {
        self.title = title
        _isOn = isOn
        self.refusal = refusal
        self.ask = ask
    }

    var body: some View {
        SwitchRow(title, isOn: Binding { isOn || isAsking } set: { wanted in if wanted { turnOn() } else { isOn = false } })
            .disabled(isAsking)
    }

    private func turnOn() {
        isAsking = true
        Task {
            isOn = await ask()
            if !isOn { model.notice = String(localized: refusal) }
            isAsking = false
        }
    }
}

/// A row whose value opens a menu of choices.
struct MenuRow<Choice: Hashable>: View {
    let title: LocalizedStringKey
    let choices: [(Choice, LocalizedStringKey)]
    @Binding var selection: Choice

    init(_ title: LocalizedStringKey, _ choices: [(Choice, LocalizedStringKey)], selection: Binding<Choice>) {
        self.title = title
        self.choices = choices
        _selection = selection
    }

    var body: some View {
        ValueRow(title) {
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(choices, id: \.0) { choice in Text(choice.1).tag(choice.0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(choices.first { $0.0 == selection }?.1 ?? "")
                    Icon(.chevron, size: 16).rotationEffect(.degrees(90))
                }
                .foregroundStyle(.muted).frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

/// A number typed in place. A tap clears it for the new one, and the old one comes back when nothing is typed.
struct NumberField: View {
    @Binding var value: Double
    var decimals = 0
    @State private var text = ""
    @State private var before = 0.0
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(shown(before), text: $text)
            .keyboardType(decimals == 0 ? .numberPad : .decimalPad)
            .focused($isFocused)
            .frame(minHeight: 44).contentShape(.rect)
            .onTapGesture { isFocused = true }
            .onChange(of: value, initial: true) { if !isFocused { text = shown(value) } }
            .onChange(of: isFocused) {
                if isFocused { (before, text) = (value, "") } else { text = shown(value) }
            }
            .onChange(of: text) {
                guard isFocused else { return }
                let typed = (try? Double(text, format: .number)).map { min(99_999, max(0, $0)) } ?? before
                if typed != value { value = typed }
            }
    }

    private func shown(_ number: Double) -> String { number.formatted(.number.precision(.fractionLength(decimals))) }
}

/// A row with a whole number to change in place.
struct NumberRow: View {
    let title: LocalizedStringKey
    var icon: IconName?
    let unit: LocalizedStringKey
    @Binding var value: Double

    init(_ title: LocalizedStringKey, icon: IconName? = nil, unit: LocalizedStringKey, value: Binding<Double>) {
        self.title = title
        self.icon = icon
        self.unit = unit
        _value = value
    }

    var body: some View {
        ValueRow(title, icon: icon) {
            HStack(spacing: 4) {
                NumberField(value: $value).multilineTextAlignment(.trailing).foregroundStyle(.ink)
                Text(unit)
            }
        }
    }
}

// What a profile can hold, for the first launch and for Personal details.

extension Profile.Sex {
    static var choices: [(Self, LocalizedStringKey)] { [(.female, "Female"), (.male, "Male"), (.unspecified, "Prefer not to say")] }
}

extension Profile.Workouts {
    static var choices: [(Self, LocalizedStringKey)] { [(.zeroToTwo, "0 to 2"), (.threeToFive, "3 to 5"), (.sixOrMore, "6 or more")] }
}

extension Profile.Diet {
    static var choices: [(Self, LocalizedStringKey)] {
        [
            (.balanced, "Balanced"), (.highProtein, "High protein"), (.lowCarb, "Low carb"), (.keto, "Keto"), (.pescatarian, "Pescatarian"),
            (.vegetarian, "Vegetarian"), (.vegan, "Vegan"),
        ]
    }
}

extension Double {
    /// Kilograms as the user reads them, such as "71.0 kg" or "156.5 lb".
    func asWeight(_ units: CalorieCore.Settings.Units, decimals: ClosedRange<Int> = 1...1) -> String {
        Measurement(value: self, unit: UnitMass.kilograms).converted(to: units == .metric ? .kilograms : .pounds)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(decimals))))
    }
}
