import CalorieCore
import PhotosUI
import SwiftUI

/// Picks pictures from the library, then waits for the check mark like the camera does.
struct PhotosView: View {
    @Environment(AppModel.self) private var model
    @State private var request = MealRequest()
    @State private var shot: Shot?
    @State private var showsLibrary = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var hasFailed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let shot { StillPicture(image: shot.image) } else if !picked.isEmpty { ProgressView().controlSize(.large).tint(.white) }
            VStack(spacing: 28) {
                RoundButton(.close) { model.cover = nil }
                    .foregroundStyle(.ink).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
                    .environment(\.colorScheme, .dark)
                Spacer(minLength: 0)
                if let shot {
                    GlassField("Add a note", text: $request.note).padding(.horizontal, 20).environment(\.colorScheme, .dark)
                    ZStack {
                        Shutter(isCheck: true) { model.count(shot, with: request) }
                        DetailsButton(request: $request).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    // The same place as in the camera, above its switch.
                    .padding(.horizontal, 32).padding(.bottom, 56)
                }
            }
        }
        .statusBarHidden()
        .photosPicker(isPresented: $showsLibrary, selection: $picked, maxSelectionCount: 4, matching: .images, preferredItemEncoding: .current)
        .onAppear { showsLibrary = true }
        .onChange(of: showsLibrary) { if !showsLibrary { closeWhenEmpty() } }
        .task(id: picked) {
            guard !picked.isEmpty else { return }
            shot = await Shot(picked)
            hasFailed = shot == nil
        }
        .alert("A picture could not be opened. Check your connection, or pick another one.", isPresented: $hasFailed) {
            Button("OK") {
                picked = []
                showsLibrary = true
            }
        }
    }

    /// The picker does not say that it was cancelled. What was picked may come a moment later, and the picker has to be gone first.
    private func closeWhenEmpty() {
        Task {
            try? await Task.sleep(for: .seconds(0.6))
            if picked.isEmpty, !showsLibrary { model.cover = nil }
        }
    }
}
