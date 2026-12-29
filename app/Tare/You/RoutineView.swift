import CalorieCore
import SwiftUI
import UIKit

/// Connects the user's own Claude routine: sign in, make the routine, paste its address and token.
struct RoutineView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openUrl
    @State private var isSaved = false
    @State private var asksForRelay = false
    @State private var relayAddress = ""
    @State private var address = ""
    @State private var token = ""
    @State private var hasCopied = false
    @State private var hasOpened = false
    @State private var isTesting = false
    @State private var message: String?

    private var relay: URL? { URL(typed: relayAddress) }
    private var routineId: String? { RoutineClient.Routine.id(in: address) }
    private var cleanToken: String? {
        let text = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("sk-ant-oat01-") ? text : nil
    }
    private var isFilled: Bool { relay != nil && routineId != nil && cleanToken != nil }

    var body: some View {
        SettingsPage("Claude routine", save: isFilled && !isSaved && !isTesting ? { saveAndClose() } : nil) {
            RowGroup {
                SetupRow("Transbay account", step: 1, isDone: model.username != nil, note: savesDiary) { SignInMenu(problem: $message) }
                if isSaved {
                    SetupRow("Routine", step: 2, isDone: true) { SavedMenu(replace: { isSaved = false }, remove: remove) }
                } else {
                    steps
                }
            }
            .disabled(isTesting)
            CheckResult(isChecking: isTesting, text: hint ?? message)
            if isSaved || isFilled {
                WideButton("Test") { isTesting = true }.disabled(isTesting || model.username == nil)
            }
            if !isSaved && !asksForRelay {
                quietRow("Use another relay") { asksForRelay = true }
            }
            if let username = model.username {
                quietRow("Sign out", value: username) { Task { await model.signOut() } }.disabled(isTesting || model.isDeletingCopy)
            }
        }
        .onAppear(perform: read)
        .onChange(of: model.username) { changed() }
        .task(id: isTesting) { if isTesting { await test() } }
    }

    @ViewBuilder private var steps: some View {
        let next = asksForRelay ? 3 : 2
        if asksForRelay {
            SetupRow("Relay", step: 2, isDone: relay != nil) { ProviderField(prompt: Text(verbatim: "https://"), text: $relayAddress) }
        }
        SetupRow("Copy the prompt", step: next, isDone: hasCopied) {
            Button(action: copyPrompt) { CapsuleFace("Copy") }.buttonStyle(.plain).disabled(relay == nil)
        }
        SetupRow("Create the routine", step: next + 1, isDone: hasOpened, note: access) {
            Button(action: openRoutines) { CapsuleFace("Open") }.buttonStyle(.plain)
        }
        SetupRow("Address", step: next + 2, isDone: routineId != nil, note: "Add an API trigger, then copy its URL.") {
            ProviderField(prompt: Text("Paste"), text: $address)
        }
        SetupRow("Token", step: next + 3, isDone: cleanToken != nil, note: "Tap Generate token, then copy it.") {
            ProviderField(prompt: Text("Paste"), text: $token, isSecret: true)
        }
    }

    /// Said before the sign-in, because saving starts with it.
    private var savesDiary: LocalizedStringKey? { model.username == nil && model.settings.savesToAccount ? "Your diary is saved there too." : nil }

    /// What the routine may reach.
    private var access: LocalizedStringKey? {
        relay?.host().map { "Allowed domain: \($0). No connectors or repositories." }
    }

    private var hint: String? {
        if isSaved { return nil }
        if asksForRelay, !relayAddress.isEmpty, relay == nil { return String(localized: "The relay's address has to start with https.") }
        if !address.isEmpty, routineId == nil { return String(localized: "The routine's address ends in /fire.") }
        if !token.isEmpty, cleanToken == nil { return String(localized: "The token starts with sk-ant-oat01.") }
        return nil
    }

    private func quietRow(_ title: LocalizedStringKey, value: String = "", action: @escaping () -> Void) -> some View {
        RowGroup {
            Button(action: action) { ValueRow(title) { Text(value) } }.buttonStyle(.plain)
        }
    }

    private func read() {
        let relay = model.secrets.relay
        isSaved = model.secrets.routine != nil && relay != nil
        relayAddress = relay?.absoluteString ?? ""
        asksForRelay = relay == nil || relay != AppConfig.relay
    }

    private func copyPrompt() {
        guard let relay else { return }
        UIPasteboard.general.string = RoutineClient.setupPrompt(relay: relay)
        hasCopied = true
    }

    private func openRoutines() {
        openUrl(URL(string: "https://claude.ai/code/routines")!)
        hasOpened = true
    }

    private func save() {
        guard let relay, let routineId, let cleanToken else { return }
        model.secrets.relay = relay == AppConfig.relay ? nil : relay
        model.secrets.routine = RoutineClient.Routine(id: routineId, token: cleanToken)
        (address, token, isSaved) = ("", "", true)
        changed()
    }

    private func saveAndClose() {
        save()
        dismiss()
    }

    private func remove() {
        model.secrets.routine = nil
        isSaved = false
        changed()
    }

    /// Another provider stays the chosen one until the routine is ready.
    private func changed() {
        if model.settings.provider == .routine || model.state(of: .routine) == .connected { model.providerChanged(to: .routine) }
    }

    /// Counts a banana, which shows that the relay, the routine and its token work together.
    private func test() async {
        defer { isTesting = false }
        message = nil
        if !isSaved { save() }
        guard let routine = model.secrets.routine, let relay = model.secrets.relay else { return }
        // A locked phone would stop the test.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }

        let client = RoutineClient(routine: routine, relay: relay) { [signIn = model.signIn] in try await signIn.accessToken() }
        let meal = MealRequest(note: "one medium banana")
        let start = ContinuousClock.now
        do {
            let id = try await client.start(meal)
            defer { Task { await client.discard(id) } }
            var isCounted = false
            repeat {
                try await Task.sleep(for: .seconds(2))
                // A lost connection is no failure: the answer waits on the relay.
                do { isCounted = try await client.collect(id, request: meal) != nil } catch ModelError.network {}
            } while !isCounted && start.duration(to: .now) < .seconds(180)
            let time = start.duration(to: .now).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
            message = isCounted
                ? String(localized: "It works. That took \(time).")
                : String(localized: "No answer after 3 minutes. Look at the routine's last run on claude.ai.")
        } catch TransbayAccounts.Failure.signedOut {
            await model.signOut()
            message = String(localized: "Sign in again, then test.")
        } catch ModelError.badKey {
            message = String(localized: "Claude refused the address or the token. Replace them.")
        } catch ModelError.badAnswer {
            message = String(localized: "The answer was not a meal. Copy the prompt into the routine again.")
        } catch {
            message = plainText(error)
        }
    }
}
