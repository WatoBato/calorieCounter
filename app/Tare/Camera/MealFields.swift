import CalorieCore
import SwiftUI

// What the camera and the photo library both show over a picture of food.

/// What the user can tell about the food: four chips, and a line for a note.
struct MealFields: View {
    @Binding var request: MealRequest
    let showsNote: Bool
    @State private var field: DetailsView.Field?

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 10) {
                if showsNote { GlassField("Add a note", text: $request.note) }
                HStack(spacing: 10) {
                    chip(.pin, request.place.isEmpty ? Text("Place") : Text(request.place), opens: .place)
                    ContainerMenu(vessel: $request.vessel) { face(.bowl, Text(request.vessel?.name ?? "Container")) }
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
                    chip(.ruler, request.dimensions.isEmpty ? Text("Size") : Text(request.dimensions), opens: .size)
                    chip(.scale, request.knownGrams.map { Text("\($0.whole) g") } ?? Text("Weight"), opens: .weight)
                }
            }
        }
        .padding(.horizontal, 20)
        .environment(\.colorScheme, .dark)
        .sheet(item: $field) { DetailsView(request: $request, focus: $0) }
    }

    private func chip(_ icon: IconName, _ text: Text, opens target: DetailsView.Field) -> some View {
        Button { field = target } label: { face(icon, text) }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
    }

    private func face(_ icon: IconName, _ text: Text) -> some View {
        VStack(spacing: 4) {
            Icon(icon, size: 21)
            text.font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(.ink)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity).frame(height: 64)
        .contentShape(.rect(cornerRadius: 22))
    }
}

/// One line to type in, in glass.
struct GlassField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String

    init(_ prompt: LocalizedStringKey, text: Binding<String>) {
        self.prompt = prompt
        _text = text
    }

    var body: some View {
        TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Color.ink.opacity(0.7)))
            .font(.system(size: 17)).foregroundStyle(.ink)
            .submitLabel(.done)
            .padding(.horizontal, 20).frame(height: 48)
            .glassEffect(.regular, in: .capsule)
    }
}

/// The big white button. It takes the picture, and then has a check mark to count it.
struct Shutter: View {
    let isCheck: Bool
    let action: () -> Void
    @State private var presses = 0

    var body: some View {
        Button {
            presses += 1
            action()
        } label: {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: 4)
                Circle().fill(.white).padding(9)
                if isCheck { Icon(.check, size: 34).foregroundStyle(.black).transition(.scale(scale: 0.5).combined(with: .opacity)) }
            }
            .frame(width: 76, height: 76)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact, trigger: presses)
        .accessibilityIdentifier("shutter")
    }
}

/// A picture over the whole screen. One that is not tall shows in full, on black.
struct StillPicture: View {
    let image: UIImage

    var body: some View {
        Color.black
            .overlay { Image(uiImage: image).resizable().aspectRatio(contentMode: image.size.height > image.size.width ? .fill : .fit) }
            .clipped()
            .ignoresSafeArea()
    }
}

extension AppModel {
    /// Sends a meal off to be counted and closes the cover. A second tap on the way out does nothing.
    func count(_ shot: Shot, with request: MealRequest) {
        guard cover != nil else { return }
        var request = request
        request.photos = shot.photos
        count(request, photo: shot.photos.first?.data)
        cover = nil
    }
}
