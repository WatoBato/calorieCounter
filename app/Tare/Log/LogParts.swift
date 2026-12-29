import CalorieCore
import SwiftUI

extension View {
    /// The round button that closes a small sheet.
    func closeButton(_ close: @escaping () -> Void) -> some View {
        toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close, action: close) } }
    }
}

/// A roomy field to type in, with a microphone that writes down what the user says.
struct WordsField: View {
    private let prompt: LocalizedStringKey
    @Binding private var text: String
    private let dictation: Dictation
    @FocusState private var isTyping: Bool
    @Environment(\.scenePhase) private var scene

    init(_ prompt: LocalizedStringKey, text: Binding<String>, dictation: Dictation) {
        self.prompt = prompt
        _text = text
        self.dictation = dictation
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            TextField(dictation.phase == .listening ? "Listening" : prompt, text: $text, axis: .vertical)
                .font(.system(size: 20)).lineLimit(4, reservesSpace: true).focused($isTyping)
            microphone
        }
        .padding(16)
        .card()
        .onTapGesture { isTyping = true }
        .onAppear { isTyping = true }
        .onChange(of: isTyping) { if isTyping { stop() } }
        .onChange(of: scene) { if scene == .background { stop() } }
        .onDisappear(perform: stop)
        .alert(dictation.problem ?? "", isPresented: Binding { dictation.problem != nil } set: { if !$0 { dictation.problem = nil } }) {
            Button("OK") {}
        }
    }

    private var microphone: some View {
        let isOff = dictation.phase == .off
        return Button {
            isTyping = false
            if isOff { dictation.start(after: text) { text = $0 } } else { stop() }
        } label: {
            Group {
                switch dictation.phase {
                case .off: Icon(.mic, size: 25)
                case .starting, .ending: ProgressView().tint(.onInk)
                case .listening: RoundedRectangle(cornerRadius: 5).frame(width: 18, height: 18)
                }
            }
            .foregroundStyle(isOff ? Color.ink : .onInk)
            .frame(width: 54, height: 54)
            .background(isOff ? Color.track : .ink, in: .circle)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: dictation.phase)
    }

    private func stop() { Task { await dictation.stop() } }
}
