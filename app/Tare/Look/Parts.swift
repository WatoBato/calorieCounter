import CalorieCore
import SwiftUI

// Shared parts of the screens. Keep new ones here only when two screens need them.

extension View {
    /// The raised card of the design: white on grey, or charcoal on black.
    func card(radius: CGFloat = 26) -> some View { background(.card, in: .rect(cornerRadius: radius)) }

    /// Big title of a tab.
    func titleStyle(_ size: CGFloat = 34) -> some View { font(.system(size: size, weight: .bold)).tracking(-size * 0.02) }

    /// The one big number of a screen.
    func bigNumberStyle(_ size: CGFloat = 60) -> some View { font(.system(size: size, weight: .bold)).tracking(-size * 0.04).monospacedDigit() }

    /// Small grey text.
    func smallStyle() -> some View { font(.system(size: 13)).foregroundStyle(.muted) }
}

/// A round glass button, 44 points.
struct RoundButton: View {
    let icon: IconName
    var size: CGFloat = 44
    let action: () -> Void

    init(_ icon: IconName, size: CGFloat = 44, action: @escaping () -> Void) {
        self.icon = icon
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) { Icon(icon, size: 21).frame(width: size, height: size).contentShape(.circle) }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityIdentifier(icon.rawValue)
    }
}

/// The wide black button at the foot of a screen, or a glass one beside it.
struct WideButton: View {
    let title: LocalizedStringKey
    var isMain = true
    let action: () -> Void

    init(_ title: LocalizedStringKey, isMain: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.isMain = isMain
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 56).contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isMain ? Color.onInk : .ink)
        .modifier(WideButtonBack(isMain: isMain))
    }
}

private struct WideButtonBack: ViewModifier {
    let isMain: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if isMain { content.background(isEnabled ? Color.ink : .mid, in: .capsule) } else { content.glassEffect(.regular.interactive(), in: .capsule) }
    }
}

/// The pill with two or three choices: Summary and Label, or Week, Month and Weight.
struct PillPicker<Choice: Hashable>: View {
    let choices: [(value: Choice, title: LocalizedStringKey)]
    @Binding var selection: Choice
    @Namespace private var space

    init(_ choices: [(Choice, LocalizedStringKey)], selection: Binding<Choice>) {
        self.choices = choices.map { (value: $0.0, title: $0.1) }
        _selection = selection
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.value) { choice in
                Button { withAnimation(.snappy(duration: 0.25)) { selection = choice.value } } label: {
                    Text(choice.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.ink)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background {
                            if selection == choice.value {
                                Capsule().fill(.segment).shadow(color: .black.opacity(0.1), radius: 3, y: 1).matchedGeometryEffect(id: "pill", in: space)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(.track, in: .capsule)
    }
}

/// Protein, carbs and fat in one small line, each with its icon.
struct MacroLine: View {
    let nutrients: Nutrients
    let size: CGFloat

    init(_ nutrients: Nutrients, size: CGFloat = 13) {
        self.nutrients = nutrients
        self.size = size
    }

    var body: some View {
        HStack(spacing: size - 2) {
            part(.protein, nutrients.protein)
            part(.carbs, nutrients.carbs)
            part(.fat, nutrients.fat)
        }
        .font(.system(size: size)).monospacedDigit().foregroundStyle(.muted).fixedSize()
    }

    private func part(_ icon: IconName, _ grams: Double) -> some View {
        HStack(spacing: 3) {
            Icon(icon, size: size + 2).foregroundStyle(icon.color)
            Text(size > 13 ? "\(grams.whole) g" : grams.whole)
        }
    }
}

/// The small square picture of a meal, or an icon when it has none.
struct MealThumb: View {
    let photo: String?
    let origin: LoggedMeal.Origin
    var size: CGFloat = 50
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let image = photo.flatMap({ model.thumbnail($0) }) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.track
                    Icon(origin.icon, size: size * 0.46).foregroundStyle(.muted)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.3))
    }
}

/// One row of a list of foods: picture, name, macros, calories. Put anything on the right with `trailing`.
struct FoodRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var nutrients: Nutrients?
    var photo: String?
    var origin = LoggedMeal.Origin.search
    let trailing: Trailing

    init(
        _ title: String, detail: String? = nil, nutrients: Nutrients? = nil, photo: String? = nil, origin: LoggedMeal.Origin = .search,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.detail = detail
        self.nutrients = nutrients
        self.photo = photo
        self.origin = origin
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 13) {
            MealThumb(photo: photo, origin: origin)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 17, weight: .medium)).lineLimit(2)
                if let nutrients { MacroLine(nutrients) }
                if let detail { Text(detail).smallStyle() }
            }
            Spacer(minLength: 0)
            trailing
        }
        .foregroundStyle(.ink)
        .frame(minHeight: 68)
        .contentShape(.rect)
    }
}

/// Rows in a rounded card with thin lines between them, and a small grey heading above when there is one.
struct RowGroup<Rows: View>: View {
    let title: LocalizedStringKey?
    let rows: Rows

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.system(size: 15)).foregroundStyle(.muted).padding(.horizontal, 18) }
            VStack(spacing: 0) {
                Group(subviews: rows) { rows in
                    ForEach(rows) { row in
                        row
                        if row.id != rows.last?.id { Thin() }
                    }
                }
            }
            .padding(.horizontal, 18)
            .card()
        }
    }
}

/// A thin line between rows.
struct Thin: View {
    var body: some View { Rectangle().fill(.line).frame(height: 1) }
}

/// A row with its value on the right. Use inside `RowGroup`.
struct ValueRow<Value: View>: View {
    let title: LocalizedStringKey
    var icon: IconName?
    let value: Value

    init(_ title: LocalizedStringKey, icon: IconName? = nil, @ViewBuilder value: () -> Value) {
        self.title = title
        self.icon = icon
        self.value = value()
    }

    var body: some View {
        HStack(spacing: 12) {
            if let icon { Icon(icon).foregroundStyle(icon.color) }
            Text(title)
            Spacer(minLength: 8)
            value.foregroundStyle(.muted)
        }
        .font(.system(size: 17)).foregroundStyle(.ink)
        .frame(minHeight: 54).contentShape(.rect)
    }
}

/// A row that opens another screen of the same tab.
struct LinkRow: View {
    let title: LocalizedStringKey
    var icon: IconName?
    let value: String
    let route: Route

    init(_ title: LocalizedStringKey, icon: IconName? = nil, value: String = "", to route: Route) {
        self.title = title
        self.icon = icon
        self.value = value
        self.route = route
    }

    var body: some View {
        NavigationLink(value: route) {
            ValueRow(title, icon: icon) {
                HStack(spacing: 6) {
                    Text(value)
                    Icon(.chevron, size: 16).foregroundStyle(.mid)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// A tile with one number, as on Progress.
struct NumberTile: View {
    var icon: IconName?
    let value: String
    let title: LocalizedStringKey

    init(_ value: String, _ title: LocalizedStringKey, icon: IconName? = nil) {
        self.icon = icon
        self.value = value
        self.title = title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let icon { Icon(icon, size: 24).foregroundStyle(icon.color).padding(.bottom, 7) }
            Text(value).font(.system(size: 24, weight: .bold)).tracking(-0.5).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(title).smallStyle()
        }
        .foregroundStyle(.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 15)
        .background(.tile, in: .rect(cornerRadius: 24))
    }
}

extension LoggedMeal.Origin {
    var icon: IconName {
        switch self {
        case .photo: .camera
        case .barcode: .barcode
        case .label: .label
        case .search: .search
        case .describe: .mic
        case .saved: .saved
        }
    }
}
