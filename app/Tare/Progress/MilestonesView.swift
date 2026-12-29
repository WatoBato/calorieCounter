import CalorieCore
import SwiftUI

struct MilestonesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3), spacing: 28) {
                ForEach(model.milestones) { MilestoneMark(milestone: $0, isReached: model.isReached($0)) }
            }
            .padding(20)
        }
        .background(.base)
        .navigationTitle("Milestones")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension AppModel {
    var milestones: [Milestone] { Milestones.all(for: diary.milestoneFacts(now: now, calendar: calendar)) }
    /// Once reached, a milestone stays reached.
    func isReached(_ milestone: Milestone) -> Bool { milestone.isReached || diary.about.milestones.contains(milestone.id) }
}

/// A picture in a ring that fills with the progress, and turns solid when it is full. Tap for what it takes.
private struct MilestoneMark: View {
    let milestone: Milestone
    let isReached: Bool
    @State private var showsDetail = false

    var body: some View {
        Button { showsDetail = true } label: {
            VStack(spacing: 10) {
                Ring(milestone.progress, width: 5) {
                    // Over the ring, which would leave a thin line inside it.
                    if isReached { Circle().fill(Color.ink) }
                    picture.foregroundStyle(isReached ? Color.onInk : Color.muted)
                }
                .frame(width: 88, height: 88)
                Text(milestone.title).font(.system(size: 13, weight: .medium)).foregroundStyle(isReached ? Color.ink : Color.muted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showsDetail) {
            Text(milestone.detail).font(.system(size: 15)).foregroundStyle(.ink).multilineTextAlignment(.center)
                .frame(width: 210).fixedSize(horizontal: false, vertical: true).padding(18)
                .presentationCompactAdaptation(.popover)
        }
    }

    @ViewBuilder private var picture: some View {
        if let symbol = Self.symbols[milestone.id] {
            Image(systemName: symbol).font(.system(size: 28, weight: .medium))
        } else {
            Icon(Self.icons[milestone.id] ?? .check, size: 34)
        }
    }

    private static let icons: [String: IconName] = [
        "meals1": .carbs, "waterGoal": .water, "onTarget7": .target, "onTarget30": .ruler, "firstBarcode": .barcode, "weightGoal": .scale,
    ]
    private static let symbols = [
        "streak3": "cup.and.saucer", "streak7": "fork.knife", "streak14": "stove", "streak30": "calendar", "streak50": "leaf",
        "streak100": "frying.pan", "streak365": "carrot", "threeMeals": "3.square",
        "meals5": "hand.raised.fingers.spread", "meals50": "cabinet", "meals500": "party.popper",
    ]
}
