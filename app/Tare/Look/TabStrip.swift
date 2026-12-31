import SwiftUI

/// The floating bar: three tabs in glass, and the plus button beside them.
struct TabStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    tab(.today, .today, "Today")
                    tab(.progress, .chart, "Progress")
                    tab(.you, .person, "You")
                }
                .padding(4)
                .glassEffect(.regular.interactive(), in: .capsule)
                PlusButton()
            }
        }
        .padding(.horizontal, 20)
    }

    private func tab(_ tab: AppTab, _ icon: IconName, _ title: LocalizedStringKey) -> some View {
        Button {
            // On Today already, it leads back from an older day.
            if tab == .today, model.tab == .today { model.shownDay = model.today }
            model.tab = tab
        } label: {
            VStack(spacing: 2) {
                Icon(icon, size: 23)
                Text(title).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity).frame(height: 54)
            .background(model.tab == tab ? Color.ink.opacity(0.1) : .clear, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// Tap for the camera. Swipe up to pull the menu out of it, or hold.
struct PlusButton: View {
    @Environment(AppModel.self) private var model
    @GestureState private var isPressed = false

    /// Points to swipe before the menu starts to come out, and from there until all of it is out.
    private static let slack = 12.0, travel = 180.0
    /// Let go past this and the menu opens. Before it, the menu goes back in.
    private static let enough = 0.35

    var body: some View {
        Icon(.plus, size: 28)
            .foregroundStyle(.onInk)
            .frame(width: 62, height: 62)
            .background(.ink, in: .circle)
            .shadow(color: .black.opacity(0.14), radius: 12, y: 8)
            .scaleEffect(isPressed ? 0.92 : 1)
            .contentShape(.circle)
            .animation(.snappy(duration: 0.2), value: isPressed)
            // One gesture for all three: with SwiftUI's own, a hold also counted as a tap, or a tap as nothing.
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($isPressed) { _, isPressed, _ in isPressed = true }
                    .onChanged { touch in if !model.showsMenu { model.menuPull = pull(touch.translation.height) } }
                    .onEnded { touch in
                        guard !model.showsMenu else { return }
                        let moved = max(abs(touch.translation.width), abs(touch.translation.height))
                        if model.menuPull > Self.enough || pull(touch.predictedEndTranslation.height) > 0.8 {
                            model.showsMenu = true
                        } else if moved < 30 {
                            model.cover = .camera(.photo)
                        }
                    })
            .task(id: isPressed) {
                guard isPressed, (try? await Task.sleep(for: .milliseconds(200))) != nil, model.menuPull == 0 else { return }
                model.showsMenu = true
            }
            // Also when iOS takes the touch away, which ends no gesture.
            .onChange(of: isPressed) { if !isPressed { withAnimation(.snappy(duration: 0.25)) { model.menuPull = 0 } } }
            .sensoryFeedback(.impact, trigger: model.showsMenu) { _, isOpen in isOpen }
            .sensoryFeedback(.selection, trigger: model.menuPull > Self.enough)
            .accessibilityIdentifier("plus")
    }

    /// Follows the finger, and gives way ever less once all of the menu is out.
    private func pull(_ height: CGFloat) -> Double {
        let share = max(0, (-height - Self.slack) / Self.travel)
        return share < 1 ? share : 1 + 0.12 * (1 - 1 / share)
    }
}

/// Eight ways to log. Its close button takes the place of the plus.
struct LogMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        LogMenuBloom(progress: model.showsMenu ? 1 : model.menuPull)
            .animation(model.showsMenu ? .spring(duration: 0.45, bounce: 0.24) : .snappy(duration: 0.25), value: model.showsMenu)
    }
}

/// The menu part of the way out of the plus: a drop of glass that grows into the panel, with the tiles fanning out to their places.
/// SwiftUI draws it for each step of `progress`, whether a finger or a spring moves it.
@Animatable
private struct LogMenuBloom: View {
    var progress: Double
    @AnimatableIgnored @Environment(AppModel.self) private var model
    @AnimatableIgnored @Environment(\.colorScheme) private var scheme

    private struct Way {
        let icon: IconName
        let title: LocalizedStringKey
        let open: (AppModel) -> Void
    }

    @AnimatableIgnored private let ways: [Way] = [
        Way(icon: .photos, title: "Photos") { $0.cover = .photos },
        Way(icon: .barcode, title: "Barcode") { $0.cover = .camera(.barcode) },
        Way(icon: .label, title: "Label") { $0.cover = .camera(.label) },
        Way(icon: .search, title: "Search") { $0.cover = .search(.recent) },
        Way(icon: .mic, title: "Describe") { $0.panel = .describe },
        Way(icon: .saved, title: "Saved") { $0.cover = .search(.saved) },
        Way(icon: .run, title: "Exercise") { $0.panel = .exercise },
        Way(icon: .scale, title: "Weight") { $0.panel = .weight },
    ]

    private static let plus = 62.0, gap = 14.0, inset = 12.0, spacing = 9.0, tileHeight = 88.0
    private static let columns = 4

    init(progress: Double) { self.progress = progress }

    var body: some View {
        if progress > 0.001 {
            ZStack {
                Color.black.opacity((scheme == .dark ? 0.5 : 0.22) * min(1, progress)).ignoresSafeArea().onTapGesture(perform: close)
                GeometryReader { space in menu(width: space.size.width).frame(maxHeight: .infinity, alignment: .bottom) }.padding(.horizontal, 20)
            }
            .transition(.identity)
            .allowsHitTesting(model.showsMenu)
        }
    }

    private func menu(width: Double) -> some View {
        let height = 2 * Self.tileHeight + Self.spacing + 2 * Self.inset
        // It rises first and then spreads, so that it leaves the plus as a drop.
        let (rise, spread) = (eased(progress / 0.8), eased((progress - 0.12) / 0.88))
        let over = max(0, progress - 1)
        let glass = CGSize(width: mix(Self.plus, width, spread), height: mix(Self.plus, height, rise) * (1 + over))
        return ZStack(alignment: .bottomTrailing) {
            Color.clear.frame(width: glass.width, height: glass.height)
                .glassEffect(.regular, in: .rect(cornerRadius: mix(Self.plus / 2, 36, spread)))
                .padding(.bottom, mix(0, Self.plus + Self.gap, rise))
            ForEach(ways.indices, id: \.self) { index in tile(index, width: width, height: height) }
            Button(action: close) {
                Icon(.plus, size: 28).rotationEffect(.degrees(45 * progress)).foregroundStyle(.onInk)
                    .frame(width: Self.plus, height: Self.plus).background(.ink, in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("closeMenu")
        }
        .frame(width: width, alignment: .trailing)
    }

    /// Flies from the plus to its place on a curve, the nearest first.
    private func tile(_ index: Int, width: Double, height: Double) -> some View {
        let (column, row) = (index % Self.columns, index / Self.columns)
        let tileWidth = (width - 2 * Self.inset - Double(Self.columns - 1) * Self.spacing) / Double(Self.columns)
        // From the middle of the plus to the middle of the tile's place.
        let x = Self.inset + (Double(column) + 0.5) * tileWidth + Double(column) * Self.spacing - (width - Self.plus / 2)
        let y = Self.inset + (Double(row) + 0.5) * Self.tileHeight + Double(row) * Self.spacing - (height + Self.gap + Self.plus / 2)
        let steps = Double(Self.columns - 1 - column) + Double(1 - row)
        let wait = 0.04 + 0.055 * steps
        let way = max(0, (progress - wait) / (1 - wait))
        let bend = 26 * sin(.pi * min(1, way))
        return Button {
            close()
            ways[index].open(model)
        } label: {
            VStack(spacing: 8) {
                Icon(ways[index].icon, size: 25)
                Text(ways[index].title).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.ink)
            .frame(width: tileWidth, height: Self.tileHeight)
            .background(Color.segment.opacity(0.55), in: .rect(cornerRadius: 24))
            .contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .scaleEffect(0.25 + 0.75 * way)
        .rotationEffect(.degrees(24 * (1 - min(1, way))))
        .opacity(min(1, way * 1.8))
        .offset(x: x * way + (tileWidth - Self.plus) / 2, y: y * way - bend + (Self.tileHeight - Self.plus) / 2)
    }

    private func close() { model.showsMenu = false }

    private func mix(_ start: Double, _ end: Double, _ share: Double) -> Double { start + (end - start) * share }

    /// Slow at both ends, and held between 0 and 1.
    private func eased(_ share: Double) -> Double {
        let share = min(1, max(0, share))
        return share * share * (3 - 2 * share)
    }
}
