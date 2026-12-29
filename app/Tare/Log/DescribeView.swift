import CalorieCore
import SwiftUI

/// A meal in the user's own words, typed or said.
struct DescribeView: View {
    @Environment(AppModel.self) private var model
    @State private var request = MealRequest()
    @State private var dictation = Dictation()
    @State private var showsDetails = false
    @State private var isSent = false

    var body: some View {
        let isEmpty = request.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        NavigationStack {
            SettingsPage("Describe", save: isEmpty ? nil : { send() }) {
                WordsField("What did you eat?", text: $request.note, dictation: dictation)
                details.frame(maxWidth: .infinity, alignment: .leading)
            }
            .closeButton { model.panel = nil }
        }
        .presentationBackground(.group)
        .presentationDetents([.height(370)])
        .interactiveDismissDisabled(!isEmpty)
        .sheet(isPresented: $showsDetails) { DetailsView(request: $request, focus: .place) }
        .sensoryFeedback(.success, trigger: isSent)
    }

    private var details: some View {
        let given = [!request.place.isEmpty, request.vessel != nil, !request.dimensions.isEmpty, request.knownGrams != nil].filter { $0 }.count
        return Button {
            Task {
                await dictation.stop()
                showsDetails = true
            }
        } label: {
            HStack(spacing: 6) {
                Text("Details")
                if given > 0 { Text(given, format: .number).foregroundStyle(.muted) }
            }
            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.ink)
            .padding(.horizontal, 18).frame(height: 44).contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func send() {
        Task {
            await dictation.stop()
            // A second tap on the way out does nothing.
            guard model.panel != nil else { return }
            model.count(request)
            isSent = true
            model.panel = nil
        }
    }
}
