import CalorieCore
import SwiftUI

/// Picks the AI that counts meals. One that is not set up yet opens its set-up first.
struct ProviderView: View {
    private struct SetUp: Identifiable { let id: CalorieCore.Settings.Provider }

    @Environment(AppModel.self) private var model
    @State private var setUp: SetUp?
    /// Read again after each set-up: the Keychain does not tell views about a change.
    @State private var states: [CalorieCore.Settings.Provider: ProviderState] = [:]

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
        .onAppear(perform: readStates)
        .onChange(of: model.username) { readStates() }
        .sheet(item: $setUp, onDismiss: readStates) { setUp in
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
                    if let state = states[provider] { Text(state.title) }
                    Icon(.chevron, size: 16).foregroundStyle(.mid)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func choose(_ provider: CalorieCore.Settings.Provider) {
        if model.state(of: provider) == .connected { model.providerChanged(to: provider) } else { setUp = SetUp(id: provider) }
    }

    private func readStates() {
        for provider in CalorieCore.Settings.Provider.allCases { states[provider] = model.state(of: provider) }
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

extension AppModel {
    func state(of provider: CalorieCore.Settings.Provider) -> ProviderState {
        switch provider {
        case .routine:
            guard secrets.routine != nil, secrets.relay != nil else { return .notSetUp }
            return username == nil ? .signedOut : .connected
        case .apiKey: return secrets.apiKey == nil ? .notSetUp : .connected
        case .ownServer: return secrets.ownServer == nil ? .notSetUp : .connected
        }
    }
}
