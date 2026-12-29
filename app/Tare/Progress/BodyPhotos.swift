import CalorieCore
import PhotosUI
import SwiftUI

/// Progress photos, newest first, after a button that adds one.
struct BodyPhotoStrip: View {
    @Environment(AppModel.self) private var model
    /// Set until the photo is in the diary. One that is in iCloud can take a while.
    @State private var picked: PhotosPickerItem?
    @State private var opened: BodyPhoto?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                PhotosPicker(selection: $picked, matching: .images) {
                    Icon(.plus).foregroundStyle(.ink).frame(width: 72, height: 96).background(.track, in: .rect(cornerRadius: 16))
                }
                .disabled(picked != nil)
                if picked != nil { ProgressView().frame(width: 72, height: 96).background(.track, in: .rect(cornerRadius: 16)) }
                ForEach(model.diary.about.bodyPhotos.reversed()) { photo in
                    Button { opened = photo } label: { thumbnail(photo) }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .frame(height: 96)
        .animation(.snappy, value: model.diary.about.bodyPhotos)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                await add(item)
                picked = nil
            }
        }
        .fullScreenCover(item: $opened) { BodyPhotosView(shown: $0.id) }
    }

    private func thumbnail(_ photo: BodyPhoto) -> some View {
        Color.track
            .overlay { if let image = model.thumbnail(photo.photo) { Image(uiImage: image).resizable().scaledToFill() } }
            .frame(width: 72, height: 96)
            .clipShape(.rect(cornerRadius: 16))
            .contentShape(.rect)
    }

    private func add(_ item: PhotosPickerItem) async {
        if let data = try? await item.loadTransferable(type: Data.self), let picture = await smallJpeg(data) { model.addBodyPhoto(picture) } else {
            model.notice = String(localized: "That photo could not be opened. Check your connection, or pick another one.")
        }
    }
}

/// One progress photo at a time, or the first beside the last.
private struct BodyPhotosView: View {
    @State var shown: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var compares = false
    @State private var asksToDelete = false

    private var photos: [BodyPhoto] { model.diary.about.bodyPhotos }

    var body: some View {
        VStack(spacing: 16) {
            bar
            if compares, let first = photos.first, let last = photos.last {
                HStack(spacing: 10) {
                    dated(first)
                    dated(last)
                }
                .frame(maxHeight: .infinity)
            } else {
                TabView(selection: $shown) {
                    ForEach(photos) { FullPhoto(name: $0.photo).tag($0.id) }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            if photos.count > 1 { PillPicker([(false, "One"), (true, "First and last")], selection: $compares) }
        }
        .padding(16)
        .background(.base)
        // Not in the picture that iOS keeps for the app switcher.
        .overlay { if phase != .active { Color.base.ignoresSafeArea() } }
    }

    private var bar: some View {
        ZStack {
            if !compares, let photo = photos.first(where: { $0.id == shown }) { Text(date(photo)).font(.system(size: 17, weight: .semibold)) }
            HStack {
                RoundButton(.close) { dismiss() }
                Spacer()
                if !compares {
                    RoundButton(.trash) { asksToDelete = true }
                        .confirmationDialog("Delete this photo?", isPresented: $asksToDelete, titleVisibility: .visible) {
                            Button("Delete", role: .destructive, action: delete)
                        }
                }
            }
        }
        .foregroundStyle(.ink)
    }

    private func dated(_ photo: BodyPhoto) -> some View {
        VStack(spacing: 10) {
            FullPhoto(name: photo.photo)
            Text(date(photo)).font(.system(size: 15)).foregroundStyle(.muted)
        }
    }

    private func date(_ photo: BodyPhoto) -> String { photo.day.noon(in: model.calendar).formatted(date: .abbreviated, time: .omitted) }

    /// Goes on to the next photo, or the one before the last. Closes when none is left.
    private func delete() {
        let gone = shown
        guard let index = photos.firstIndex(where: { $0.id == gone }) else { return }
        if let next = photos.dropFirst(index + 1).first ?? photos.prefix(index).last { shown = next.id } else { dismiss() }
        model.change { $0.about.bodyPhotos.removeAll { $0.id == gone } }
    }
}

private struct FullPhoto: View {
    let name: String
    @Environment(AppModel.self) private var model

    var body: some View {
        if let image = model.photo(name) {
            Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 24))
        } else {
            Color.track.clipShape(.rect(cornerRadius: 24))
        }
    }
}
