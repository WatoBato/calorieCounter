import CalorieCore
import SwiftUI

/// Shows each milestone reached just now for a few seconds, one after the other.
struct MilestoneToast: View {
    @Environment(AppModel.self) private var model

    /// Waits for the camera and the sheets to close, so that it is seen.
    private var milestone: Milestone? { model.cover == nil && model.panel == nil ? model.freshMilestones.first : nil }

    var body: some View {
        ZStack {
            if let milestone {
                HStack(spacing: 10) {
                    Icon(icon(milestone.id), size: 24)
                    Text(milestone.title).font(.system(size: 17, weight: .semibold))
                }
                .foregroundStyle(.ink)
                .padding(.leading, 16).padding(.trailing, 20).frame(height: 52)
                .glassEffect(.regular, in: .capsule)
                .id(milestone.id)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: milestone.id) {
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { model.freshMilestones.removeAll { $0.id == milestone.id } }
                }
            }
        }
        .animation(.snappy, value: milestone?.id)
        .sensoryFeedback(.success, trigger: milestone?.id) { _, id in id != nil }
    }

    private func icon(_ id: String) -> IconName {
        switch id {
        case "waterGoal": .water
        case "firstBarcode": .barcode
        case "weightGoal": .scale
        case _ where id.hasPrefix("streak"): .streak
        case _ where id.hasPrefix("onTarget"): .target
        default: .bowl
        }
    }
}
