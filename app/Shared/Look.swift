import SwiftUI
import WidgetKit

// Colours come from Assets.xcassets/Colors: .base, .group, .card, .tile, .ink, .muted, .line, .track, .onInk, .mid, .segment,
// and .protein, .carbs, .fat, .flame and .good.

enum IconName: String, CaseIterable {
    case back, barcode, bolt, bowl, burn, camera, carbs, chart, check, chevron, clock, close, fat, label, mic, more, pencil, person, photos, pin
    case plus, protein, `repeat`, ruler, run, saved, scale, search, share, steps, streak, target, today, trash, tune

    /// Protein, carbs and fat each have a colour of their own. The rest are ink.
    var color: Color {
        switch self {
        case .protein: .protein
        case .carbs: .carbs
        case .fat: .fat
        default: .ink
        }
    }
}

/// One of our own line icons. Takes the foreground style, like an SF Symbol.
struct Icon: View {
    let name: IconName
    var size: CGFloat

    init(_ name: IconName, size: CGFloat = 22) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image("\(name.rawValue)Icon").renderingMode(.template).resizable().frame(width: size, height: size)
    }
}

/// A round gauge that fills clockwise from the top. Stops at full.
struct Ring<Inside: View>: View {
    let share: Double
    let width: CGFloat
    let color: Color
    let inside: Inside
    @Environment(\.widgetRenderingMode) private var mode

    init(_ share: Double, width: CGFloat, color: Color = .ink, @ViewBuilder inside: () -> Inside = { EmptyView() }) {
        self.share = share.isFinite ? min(1, max(0, share)) : 0
        self.width = width
        self.color = color
        self.inside = inside()
    }

    var body: some View {
        ZStack {
            // Tinted and clear widgets draw every solid colour white, so there the track is see-through.
            Circle().inset(by: width / 2).stroke(mode == .fullColor ? Color.track : .ink.opacity(0.25), lineWidth: width)
            if share > 0 {
                Circle().inset(by: width / 2).trim(from: 0, to: share)
                    .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            inside
        }
    }
}

extension Double {
    /// A whole number for the screen, with the reader's thousands mark. Safe for NaN and huge values.
    var whole: String { (isFinite ? min(9_999_999, max(-9_999_999, self)) : 0).formatted(.number.precision(.fractionLength(0))) }
    /// One decimal, dropped when it is zero.
    var short: String { (isFinite ? min(9_999_999, max(-9_999_999, self)) : 0).formatted(.number.precision(.fractionLength(0...1))) }
}
