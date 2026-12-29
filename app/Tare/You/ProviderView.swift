import CalorieCore
import SwiftUI

/// Picks the AI that counts meals. One that is not set up yet opens its set-up first.
struct ProviderView: View {
    private struct SetUp: Identifiable { let id: CalorieCore.Settings.Provider }

    @Environment(AppModel.self) private var model
    @State private var setUp: SetUp?

    var body: some View {
        SettingsPage("AI Provider") {
            RowGroup {
                choice("Claude routine", .routine)
                choice("Claude API key", .apiKey)
                choice("My own server", .ownServer)
            }
            if let chosen = model.settings.provider {
                RowGroup { state(of: chosen) }
            }
            RowGroup { SwitchRow("Wait for limits to reset", isOn: model.setting(\.waitsForReset)) }
        }
        // Meals that a limit holds, or has stopped, follow the new choice.
        .onChange(of: model.settings.waitsForReset) { model.retry() }
        .sheet(item: $setUp) { setUp in
            ProviderSheet {
                if setUp.id == .routine { RoutineView() } else { ProviderKeyView(isOwnServer: setUp.id == .ownServer) }
            }
            .presentationDetents(setUp.id == .routine ? [.large] : [.medium])
        }
    }

    private func choice(_ title: LocalizedStringKey, _ provider: CalorieCore.Settings.Provider) -> some View {
        Button { choose(provider) } label: {
            ValueRow(title) {
                if model.settings.provider == provider { Icon(.check).foregroundStyle(.ink) }
            }
        }
        .buttonStyle(.plain)
    }

    private func state(of provider: CalorieCore.Settings.Provider) -> some View {
        Button { setUp = SetUp(id: provider) } label: {
            ValueRow(provider == .routine ? "Routine" : provider == .apiKey ? "API key" : "Server") {
                HStack(spacing: 6) {
                    Text(model.state(of: provider).title)
                    Icon(.chevron, size: 16).foregroundStyle(.mid)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func choose(_ provider: CalorieCore.Settings.Provider) {
        if model.state(of: provider) != .connected {
            setUp = SetUp(id: provider)
        } else if model.settings.provider != provider {
            model.providerChanged(to: provider)
        }
    }
}

enum ProviderState {
    case connected, signedOut, notSetUp

    var title: LocalizedStringKey {
        switch self {
        case .connected: "Connected"
        case .signedOut: "Signed out"
        case .notSetUp: "Not set up"
        }
    }
}
