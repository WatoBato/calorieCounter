import CalorieCore
import SwiftUI

/// Asks for a Claude API key, or for the address and key of the user's own server, and checks them before it keeps them.
struct ProviderKeyView: View {
    let isOwnServer: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isSaved = false
    @State private var address = ""
    @State private var key = ""
    @State private var isChecking = false
    @State private var problem: String?

    private var isFilled: Bool { isOwnServer ? URL(typed: address) != nil : !key.isEmpty }
    private var hint: String? {
        isOwnServer && !address.isEmpty && !isFilled ? String(localized: "The address has to start with https.") : nil
    }

    var body: some View {
        SettingsPage(isOwnServer ? "My own server" : "Claude API key", save: isFilled && !isSaved && !isChecking ? { isChecking = true } : nil) {
            RowGroup {
                if isSaved {
                    SetupRow(isOwnServer ? "Server" : "Key") {
                        SavedMenu(title: URL(typed: address)?.host().map { Text($0) } ?? Text("Saved"), replace: { isSaved = false }, remove: remove)
                    }
                } else {
                    if isOwnServer {
                        SetupRow("Address") { ProviderField(prompt: Text(verbatim: "https://example.com/v1"), text: $address) }
                    }
                    SetupRow("Key") { ProviderField(prompt: isOwnServer ? Text("If it needs one") : Text("Paste"), text: $key, isSecret: true) }
                }
            }
            .disabled(isChecking)
            if !isOwnServer && !isSaved {
                RowGroup {
                    Link(destination: URL(string: "https://platform.claude.com/settings/keys")!) {
                        ValueRow("Get a key") { Icon(.chevron, size: 16).foregroundStyle(.mid) }
                    }
                    .buttonStyle(.plain)
                }
            }
            CheckResult(isChecking: isChecking, text: hint ?? problem)
        }
        .onAppear {
            address = isOwnServer ? model.secrets.ownServer ?? "" : ""
            isSaved = isOwnServer ? !address.isEmpty : model.secrets.apiKey != nil
        }
        .task(id: isChecking) { if isChecking { await check() } }
    }

    private func check() async {
        defer { isChecking = false }
        problem = nil
        let client = if let url = URL(typed: address) {
            AnthropicClient(apiKey: key.isEmpty ? "none" : key, address: url)
        } else {
            AnthropicClient(apiKey: key)
        }
        do {
            try await client.checkKey()
            if isOwnServer { (model.secrets.ownServer, model.secrets.ownServerKey) = (address, key) } else { model.secrets.apiKey = key }
            model.providerChanged(to: isOwnServer ? .ownServer : .apiKey)
            dismiss()
        } catch ModelError.badKey {
            problem = isOwnServer
                ? String(localized: "The server refused this key.") : String(localized: "Claude does not know this key. Copy it again.")
        } catch ModelError.network where isOwnServer {
            problem = String(localized: "No answer from that address. Check it, and your internet.")
        } catch ModelError.server(status: 404, message: _) {
            problem = isOwnServer
                ? String(localized: "\(client.model) was not found there. Most addresses end in /v1.")
                : String(localized: "This key can't use \(client.model).")
        } catch {
            problem = plainText(error)
        }
    }

    private func remove() {
        if isOwnServer { (model.secrets.ownServer, model.secrets.ownServerKey) = (nil, nil) } else { model.secrets.apiKey = nil }
        model.providerChanged(to: isOwnServer ? .ownServer : .apiKey)
        address = ""
        isSaved = false
    }
}
