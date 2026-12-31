import CalorieCore
import SwiftUI

/// The plus button: tap for the camera, swipe up for the menu. Trying it ends the first launch.
struct StartTip: View {
    let finish: () -> Void
    @Environment(AppModel.self) private var model
    @State private var isPulsing = false
    /// As in `RootView`, so that the plus stays where it is when the app opens.
    @State private var foot: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Button(action: finish) {
                Text("Skip").font(.system(size: 17)).foregroundStyle(.muted).frame(height: 44).padding(.horizontal, 26).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .trailing)
            HStack(spacing: 0) {
                move("Tap") { camera } sign: { Circle().strokeBorder(.mid, lineWidth: 2).frame(width: 28, height: 28) }
                move("Swipe up") { menu } sign: { Icon(.chevron, size: 18).rotationEffect(.degrees(-90)).offset(y: -15) }
            }
            .padding(.horizontal, 20).padding(.top, 87)
            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 26) {
                Text("Try it").font(.system(size: 20, weight: .semibold))
                // The group keeps the endless animation out of a move of the button.
                PlusButton().background { pulse }.geometryGroup()
            }
            .padding(.trailing, 20).padding(.bottom, foot)
        }
        .onGeometryChange(for: CGFloat.self) { max(0, 16 - $0.safeAreaInsets.bottom) } action: { foot = $0 }
        .foregroundStyle(.ink)
        .background(.base)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .onChange(of: model.cover) { finish() }
        .onChange(of: model.showsMenu) { finish() }
    }

    private var pulse: some View {
        Circle().stroke(.mid, lineWidth: 2).padding(-12)
            .scaleEffect(isPulsing ? 1.25 : 0.86).opacity(isPulsing ? 0 : 1)
            .animation(.easeOut(duration: 1.8).repeatForever(autoreverses: false), value: isPulsing)
            .onAppear { isPulsing = true }
    }

    /// A small phone and the touch that opens what it shows.
    private func move(_ title: LocalizedStringKey, @ViewBuilder picture: () -> some View, @ViewBuilder sign: () -> some View) -> some View {
        VStack(spacing: 17) {
            picture().frame(width: 150, height: 262).clipShape(.rect(cornerRadius: 28)).padding(5).background(.track, in: .rect(cornerRadius: 33))
            HStack(spacing: 11) {
                ZStack {
                    Circle().frame(width: 13, height: 13)
                    sign()
                }
                .frame(width: 34, height: 34)
                Text(title).font(.system(size: 22, weight: .semibold))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var camera: some View {
        Image(.tipLunch).overlay(alignment: .bottom) {
            Circle().fill(.white).padding(5.5).overlay { Circle().strokeBorder(.white, lineWidth: 2.5) }
                .frame(width: 34, height: 34).padding(.bottom, 16)
        }
    }

    private var menu: some View {
        Color.mid.overlay(alignment: .bottom) {
            VStack(alignment: .trailing, spacing: 7) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4), spacing: 5) {
                    ForEach([IconName.photos, .barcode, .label, .search, .mic, .saved, .run, .scale], id: \.self) { icon in
                        Icon(icon, size: 14).frame(maxWidth: .infinity).frame(height: 32).background(.track, in: .rect(cornerRadius: 9))
                    }
                }
                .padding(6)
                .background(.card, in: .rect(cornerRadius: 15))
                Icon(.close, size: 12).foregroundStyle(.onInk).frame(width: 24, height: 24).background(.ink, in: .circle)
            }
            .padding(.horizontal, 12).padding(.bottom, 11)
        }
    }
}
