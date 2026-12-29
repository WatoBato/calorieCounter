import AuthenticationServices
import CalorieCore
import CryptoKit
import SwiftUI

/// Signs in to Transbay in the system's browser. A new account then picks its username.
struct SignInMenu: View {
    @Binding var problem: String?
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var browser
    @State private var isBusy = false
    @State private var newAccount: NewAccount?

    var body: some View {
        HStack {
            if isBusy {
                TurningRing()
            } else if model.username == nil {
                Menu {
                    Button("Continue with Apple") { signIn(with: .apple) }
                    Button("Continue with Google") { signIn(with: .google) }
                } label: {
                    CapsuleFace("Sign in")
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(item: $newAccount) { account in
            ProviderSheet { UsernameView(account: account) }.presentationDetents([.medium])
        }
    }

    private func signIn(with provider: TransbayAccounts.Provider) {
        isBusy = true
        problem = nil
        Task {
            defer { isBusy = false }
            let verifier = Self.randomText(), state = Self.randomText()
            let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64Url
            do {
                let callback = try await browser.authenticate(
                    using: model.accounts.startUrl(provider, challenge: challenge, state: state), callback: .customScheme(TransbayAccounts.scheme),
                    additionalHeaderFields: [:])
                let code = try TransbayAccounts.code(in: callback, state: state)
                switch try await model.accounts.redeem(code: code, verifier: verifier) {
                case .signedIn(let session): await model.signedIn(session)
                case .needsUsername: newAccount = NewAccount(code: code, verifier: verifier)
                }
            } catch {
                problem = plainText(error)
            }
        }
    }

    /// 32 random bytes from the system's secure source.
    private static func randomText() -> String { Data((0..<32).map { _ in UInt8.random(in: 0...255) }).base64Url }
}

private extension Data {
    /// Base64 for addresses, without padding.
    var base64Url: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// An account without a username yet. Its code is good for three minutes.
private struct NewAccount: Identifiable {
    let code, verifier: String

    var id: String { code }
}

private struct UsernameView: View {
    let account: NewAccount
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isSending = false
    @State private var problem: String?
    @FocusState private var isTyping: Bool

    private var username: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        SettingsPage("Username", save: username.isEmpty || isSending ? nil : { isSending = true }) {
            TextField("Username", text: $name).font(.system(size: 20))
                .textInputAutocapitalization(.never).autocorrectionDisabled().focused($isTyping).disabled(isSending)
                .padding(18).card()
            CheckResult(isChecking: isSending, text: problem)
        }
        .onAppear { isTyping = true }
        .task(id: isSending) { if isSending { await send() } }
    }

    private func send() async {
        defer { isSending = false }
        do {
            switch try await model.accounts.redeem(code: account.code, verifier: account.verifier, username: username) {
            case .signedIn(let session):
                await model.signedIn(session)
                dismiss()
            case .needsUsername: problem = String(localized: "Pick another username.")
            }
        } catch {
            problem = plainText(error)
        }
    }
}
