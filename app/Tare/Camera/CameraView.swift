import CalorieCore
import PhotosUI
import SwiftUI

/// The camera in its three modes. Its own `NavigationStack` leads to what a barcode or a label turns up.
struct CameraView: View {
    @State var mode: CameraMode
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var camera = Camera()
    @State private var request = MealRequest()
    /// The picture that waits for the second tap. Nil while the camera is live.
    @State private var shot: Shot?
    @State private var work: Work?
    @State private var showsLibrary = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var digits = ""
    @State private var barcode: Barcode?
    @State private var label: Data?
    @State private var problem: LocalizedStringKey?

    private enum Work { case taking, loading }

    var body: some View {
        NavigationStack {
            ZStack {
                picture
                if camera.isRefused {
                    if shot == nil { refusal }
                } else if mode == .barcode {
                    RoundedRectangle(cornerRadius: 32).strokeBorder(.white, lineWidth: 4).frame(width: 290, height: 190)
                }
                if work == .loading { ProgressView().controlSize(.large).tint(.white) }
                controls
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .task { await camera.start() }
            .onDisappear { camera.stop() }
            .navigationDestination(item: $barcode) {
                BarcodeView(barcode: $0) {
                    mode = .label
                    barcode = nil
                }
            }
            .navigationDestination(item: $label) { LabelView(photo: $0) }
        }
        .statusBarHidden(barcode == nil && label == nil)
        .onChange(of: mode, initial: true) { camera.scansBarcodes = mode == .barcode }
        .onChange(of: camera.barcode) { if let seen = camera.barcode, barcode == nil { barcode = seen } }
        .sensoryFeedback(.success, trigger: barcode) { _, new in new != nil }
        .photosPicker(
            isPresented: $showsLibrary, selection: $picked, maxSelectionCount: mode == .label ? 1 : 4, matching: .images,
            preferredItemEncoding: .current)
        .onChange(of: picked) { load() }
        .alert(problem ?? "", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK") {} }
    }

    private var picture: some View {
        ZStack {
            Color.black
            if let sample = camera.sample {
                StillPicture(image: sample)
            } else if !camera.isRefused {
                CameraPreview(camera: camera, isPaused: work != nil || shot != nil)
            }
            if let shot { StillPicture(image: shot.image) }
        }
        .ignoresSafeArea()
    }

    private var refusal: some View {
        VStack(spacing: 20) {
            Text("Tare may not use the camera.").font(.system(size: 17, weight: .semibold))
            WideButton("Open Settings", isMain: false) { URL(string: UIApplication.openSettingsURLString).map { openURL($0) } }
                .frame(width: 200)
        }
        .foregroundStyle(.ink)
        .environment(\.colorScheme, .dark)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            if shot != nil {
                GlassField("Add a note", text: $request.note).padding(.horizontal, 20).padding(.bottom, 28).environment(\.colorScheme, .dark)
            }
            VStack(spacing: 12) {
                Group { if mode == .barcode { typing } else { shutterRow } }.padding(.horizontal, 32).frame(height: 76)
                modeSwitch
            }
            .allowsHitTesting(work == nil)
            .environment(\.colorScheme, .dark)
        }
    }

    private var topBar: some View {
        HStack {
            RoundButton(.close, action: close)
            Spacer()
            if mode != .barcode, shot == nil, !camera.isRefused {
                RoundButton(.bolt) { camera.usesFlash.toggle() }
                    .overlay {
                        if camera.usesFlash {
                            Icon(.bolt, size: 21).foregroundStyle(.onInk).frame(width: 44, height: 44).background(.ink, in: .circle)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .foregroundStyle(.ink)
        .padding(.horizontal, 20)
        .environment(\.colorScheme, .dark)
    }

    private var shutterRow: some View {
        ZStack {
            if !camera.isRefused || shot != nil { Shutter(isCheck: shot != nil, action: press) }
            if shot == nil {
                RoundButton(.photos, size: 52) { showsLibrary = true }.foregroundStyle(.ink).frame(maxWidth: .infinity, alignment: .leading)
            }
            if mode == .photo, !camera.isRefused || shot != nil { DetailsButton(request: $request).frame(maxWidth: .infinity, alignment: .trailing) }
        }
    }

    private var typing: some View {
        HStack(spacing: 10) {
            GlassField("Type the digits", text: $digits).keyboardType(.numberPad)
            if !digits.isEmpty { RoundButton(.check, size: 48, action: lookUp).foregroundStyle(.ink) }
        }
    }

    private var modeSwitch: some View {
        HStack(spacing: 0) {
            modeButton("Photo", .photo)
            modeButton("Barcode", .barcode)
            modeButton("Label", .label)
        }
        .padding(3)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 60)
        .opacity(shot == nil ? 1 : 0)
    }

    private func modeButton(_ title: LocalizedStringKey, _ choice: CameraMode) -> some View {
        Button { withAnimation(.snappy(duration: 0.25)) { mode = choice } } label: {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.ink)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(mode == choice ? Color.white.opacity(0.24) : .clear, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    /// Back to the live camera first, then out.
    private func close() {
        if shot == nil { model.cover = nil } else { withAnimation(.snappy(duration: 0.25)) { shot = nil } }
    }

    private func press() {
        if let shot { return model.count(shot, with: request) }
        guard work == nil else { return }
        work = .taking
        Task { show(await camera.takePhoto(), or: "That photo could not be taken. Try again.") }
    }

    private func load() {
        guard !picked.isEmpty else { return }
        let items = picked
        picked = []
        work = .loading
        Task { show(await Shot(items), or: "A picture could not be opened. Check your connection, or pick another one.") }
    }

    private func show(_ new: Shot?, or message: LocalizedStringKey) {
        work = nil
        if new == nil { problem = message }
        if mode == .label { label = new?.photos.first?.data } else { withAnimation(.snappy(duration: 0.25)) { shot = new } }
    }

    private func lookUp() {
        if let typed = Barcode(digits) { barcode = typed } else { problem = "Those digits are not a barcode. Check them and try again." }
    }
}

#if DEBUG
#Preview { CameraView(mode: .photo).sampled() }
#endif
