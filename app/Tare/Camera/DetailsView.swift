import CalorieCore
import SwiftUI

/// What the user can tell the AI about a meal: a note, the place, the container, sizes and weight.
struct DetailsView: View {
    enum Field: Identifiable {
        case note, place, size, weight

        var id: Self { self }
    }

    @Binding var request: MealRequest
    /// Where the keyboard starts. Nil leaves it down, and the sheet low.
    let start: Field?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MealRequest
    @State private var grams: String
    @FocusState private var focus: Field?

    init(request: Binding<MealRequest>, focus: Field? = nil) {
        _request = request
        start = focus
        _draft = State(initialValue: request.wrappedValue)
        _grams = State(initialValue: request.wrappedValue.gramsText)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 14) {
                    note
                    DetailRows(request: $draft, grams: $grams, focus: $focus)
                }
                .padding(.horizontal, 20).padding(.vertical, 22)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(.ink)
        .presentationDetents(start == nil ? [.height(450), .large] : [.large])
        .presentationBackground(.group)
        .onAppear { focus = start }
    }

    private var header: some View {
        HStack {
            RoundButton(.close) { dismiss() }
            Spacer()
            Text("Details").font(.system(size: 17, weight: .semibold))
            Spacer()
            Button(action: save) {
                Icon(.check).foregroundStyle(.onInk).frame(width: 44, height: 44).background(.ink, in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20).padding(.top, 16)
    }

    private var note: some View {
        TextField("Add a note", text: $draft.note, axis: .vertical)
            .font(.system(size: 20))
            .focused($focus, equals: .note)
            .frame(minHeight: 92, alignment: .top)
            .padding(.horizontal, 18).padding(.vertical, 16)
            .card()
            .onTapGesture { focus = .note }
    }

    private func save() {
        draft.setGrams(grams)
        request = draft
        dismiss()
    }
}

/// Place, container, size and weight, each to fill in on its own line. `grams` is what was typed: put it in with `setGrams`.
struct DetailRows: View {
    @Binding var request: MealRequest
    @Binding var grams: String
    let focus: FocusState<DetailsView.Field?>.Binding

    var body: some View {
        RowGroup {
            row("Place", .pin, .place, text: $request.place)
            container
            row("Size", .ruler, .size, text: $request.dimensions)
            row("Weight", .scale, .weight, text: $grams, unit: "g").keyboardType(.numberPad)
        }
    }

    private var container: some View {
        ContainerMenu(vessel: $request.vessel) {
            ValueRow("Container", icon: .bowl) {
                HStack(spacing: 4) {
                    Text(request.vessel?.name ?? "Add")
                    Icon(.chevron, size: 16).rotationEffect(.degrees(90))
                }
                .foregroundStyle(request.vessel == nil ? Color.muted : .ink)
            }
        }
    }

    private func row(
        _ title: LocalizedStringKey, _ icon: IconName, _ field: DetailsView.Field, text: Binding<String>, unit: LocalizedStringKey? = nil
    ) -> some View {
        ValueRow(title, icon: icon) {
            HStack(spacing: 4) {
                TextField(title, text: text, prompt: Text("Add"))
                    .multilineTextAlignment(.trailing)
                    .submitLabel(.done)
                    .focused(focus, equals: field)
                if let unit, !text.wrappedValue.isEmpty { Text(unit) }
            }
            .foregroundStyle(.ink)
        }
        .onTapGesture { focus.wrappedValue = field }
    }
}

extension MealRequest {
    /// The weight as text for a field, and back.
    var gramsText: String { knownGrams?.formatted(.number.precision(.fractionLength(0)).grouping(.never)) ?? "" }
    mutating func setGrams(_ text: String) { if text != gramsText { knownGrams = (try? Double(text, format: .number)).flatMap { $0 > 0 ? $0 : nil } } }
}

/// Picks the plate, bowl or cup. `face` is the button.
struct ContainerMenu<Face: View>: View {
    @Binding var vessel: Vessel?
    @ViewBuilder let face: Face

    var body: some View {
        Menu {
            Picker("Container", selection: $vessel) {
                Text("None").tag(Vessel?.none)
                ForEach(Vessel.allCases, id: \.self) { Text($0.name).tag(Vessel?.some($0)) }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            face
        }
        .buttonStyle(.plain)
    }
}

extension Vessel {
    /// Short, for the screen. The AI gets `title`, which has the size.
    var name: LocalizedStringKey {
        switch self {
        case .dinnerPlate: "Dinner plate"
        case .saladPlate: "Salad plate"
        case .sidePlate: "Side plate"
        case .cerealBowl: "Cereal bowl"
        case .ramenBowl: "Ramen bowl"
        case .takeoutClamshell: "Takeout box"
        case .ricePlasticBowl: "Takeout bowl"
        case .mug: "Mug"
        case .tallGlass: "Tall glass"
        case .pintGlass: "Pint glass"
        }
    }
}
