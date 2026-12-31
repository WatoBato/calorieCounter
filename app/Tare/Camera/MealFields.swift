import CalorieCore
import SwiftUI

// What the camera and the photo library both show over a picture of food.

/// Opens what the user can tell about the food: place, container, size and weight. White once something is filled in.
struct DetailsButton: View {
    @Binding var request: MealRequest
    @State private var isOpen = false

    private var isFilled: Bool { !request.place.isEmpty || request.vessel != nil || !request.dimensions.isEmpty || request.knownGrams != nil }

    var body: some View {
        RoundButton(.tune, size: 52) { isOpen = true }
            .overlay {
                if isFilled {
                    Icon(.tune, size: 21).foregroundStyle(.onInk).frame(width: 52, height: 52).background(.ink, in: .circle).allowsHitTesting(false)
                }
            }
            .foregroundStyle(.ink)
            .sheet(isPresented: $isOpen) { DetailsView(request: $request) }
            .environment(\.colorScheme, .dark)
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
        count(request)
        cover = nil
    }
}
