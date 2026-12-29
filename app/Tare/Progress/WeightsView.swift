import CalorieCore
import SwiftUI

/// Every weigh-in, newest first. Swipe to delete one.
struct WeightsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Weights").font(.system(size: 17, weight: .semibold))
                RoundButton(.close) { dismiss() }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(.ink)
            .padding(16)
            List(model.diary.about.weights.reversed()) { entry in
                row(entry)
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(.line)
                    .swipeActions { Button("Delete", role: .destructive) { delete(entry) } }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ entry: WeightEntry) -> some View {
        let weight = model.shown(weightKg: entry.kg)
        return HStack {
            Text(entry.day.noon(in: model.calendar).formatted(date: .abbreviated, time: .omitted))
            Spacer()
            Text("\(weight.number) \(weight.unit)").foregroundStyle(.muted)
        }
        .font(.system(size: 17)).monospacedDigit().foregroundStyle(.ink)
        .frame(minHeight: 32)
    }

    private func delete(_ entry: WeightEntry) {
        withAnimation { model.delete(entry) }
        if model.diary.about.weights.isEmpty { dismiss() }
    }
}
