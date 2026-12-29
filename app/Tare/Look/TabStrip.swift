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

/// Tap for the camera, hold for the menu.
struct PlusButton: View {
    @Environment(AppModel.self) private var model
    @GestureState private var isPressed = false

    var body: some View {
        Icon(.plus, size: 28)
            .foregroundStyle(.onInk)
            .frame(width: 62, height: 62)
            .background(.ink, in: .circle)
            .shadow(color: .black.opacity(0.14), radius: 12, y: 8)
            .scaleEffect(isPressed ? 0.92 : 1)
            .contentShape(.circle)
            .animation(.snappy(duration: 0.2), value: isPressed)
            // One gesture for both: with SwiftUI's own two, a hold also counted as a tap, or a tap as nothing.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isPressed) { _, isPressed, _ in isPressed = true }
                    .onEnded { touch in
                        let moved = max(abs(touch.translation.width), abs(touch.translation.height))
                        if !model.showsMenu, moved < 30 { model.cover = .camera(.photo) }
                    })
            .task(id: isPressed) {
                guard isPressed, (try? await Task.sleep(for: .milliseconds(350))) != nil else { return }
                model.showsMenu = true
            }
            .sensoryFeedback(.impact, trigger: model.showsMenu) { _, isOpen in isOpen }
            .accessibilityIdentifier("plus")
    }
}

/// Nine ways to log. Its close button takes the place of the plus.
struct LogMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if model.showsMenu {
                Color.black.opacity(scheme == .dark ? 0.5 : 0.22).ignoresSafeArea().onTapGesture(perform: close).transition(.opacity)
                VStack(alignment: .trailing, spacing: 14) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        tile(.photos, "Photos") { model.cover = .photos }
                        tile(.barcode, "Barcode") { model.cover = .camera(.barcode) }
                        tile(.label, "Label") { model.cover = .camera(.label) }
                        tile(.search, "Search") { model.cover = .search(.recent) }
                        tile(.mic, "Describe") { model.panel = .describe }
                        tile(.saved, "Saved") { model.cover = .search(.saved) }
                        tile(.run, "Exercise") { model.panel = .exercise }
                        tile(.water, "Water") { model.panel = .water }
                        tile(.scale, "Weight") { model.panel = .weight }
                    }
                    .padding(13)
                    .glassEffect(.regular, in: .rect(cornerRadius: 37))
                    Button(action: close) {
                        Icon(.close, size: 25).foregroundStyle(.onInk).frame(width: 62, height: 62).background(.ink, in: .circle).contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("closeMenu")
                }
                .padding(.horizontal, 20)
                .transition(.scale(scale: 0.7, anchor: .bottomTrailing).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.28), value: model.showsMenu)
    }

    private func close() { model.showsMenu = false }

    private func tile(_ icon: IconName, _ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button {
            close()
            action()
        } label: {
            VStack(spacing: 9) {
                Icon(icon, size: 27)
                Text(title).font(.system(size: 15, weight: .medium))
            }
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity).frame(height: 96)
            .background(Color.segment.opacity(0.55), in: .rect(cornerRadius: 24))
            .contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
    }
}
