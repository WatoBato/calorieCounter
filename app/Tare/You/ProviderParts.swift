import AuthenticationServices
import CalorieCore
import SwiftUI

// Parts that the set-ups of the AI providers share.

/// A settings page as a sheet, with a round close button.
struct ProviderSheet<Page: View>: View {
    @ViewBuilder let page: Page
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            page.toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Icon(.close, size: 20).foregroundStyle(.ink) }
                }
            }
        }
    }
}

/// One line of a set-up with one control. Its number turns into a check mark once it is done.
struct SetupRow<Control: View>: View {
    private let title: LocalizedStringKey
    private let step: Int?
    private let isDone: Bool
    private let note: LocalizedStringKey?
    private let control: Control

    init(
        _ title: LocalizedStringKey, step: Int? = nil, isDone: Bool = false, note: LocalizedStringKey? = nil, @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.step = step
        self.isDone = isDone
        self.note = note
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            if let step { marker(step) }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Text(title)
                    control.frame(maxWidth: .infinity, alignment: .trailing)
                }
                .frame(minHeight: 44)
                if let note { Text(note).smallStyle().padding(.bottom, 6) }
            }
        }
        .font(.system(size: 17)).foregroundStyle(.ink)
        .padding(.vertical, 5)
    }

    private func marker(_ step: Int) -> some View {
        ZStack {
            if isDone { Icon(.check, size: 16) } else { Text(step, format: .number).font(.system(size: 14, weight: .semibold)) }
        }
        .foregroundStyle(isDone ? Color.onInk : .ink)
        .frame(width: 28, height: 28)
        .background(isDone ? Color.ink : .track, in: .circle)
    }
}

/// A place to paste or type. A secret shows as dots.
struct ProviderField: View {
    let prompt: Text
    @Binding var text: String
    var isSecret = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Group {
            if isSecret {
                SecureField("", text: $text, prompt: prompt).keyboardType(.asciiCapable)
            } else {
                TextField("", text: $text, prompt: prompt).keyboardType(.URL)
            }
        }
        .multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
        .focused($isFocused)
        .frame(minHeight: 44).contentShape(.rect)
        .onTapGesture { isFocused = true }
    }
}

/// The face of a small black button in a row.
struct CapsuleFace: View {
    private let title: LocalizedStringKey
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.onInk).fixedSize()
            .padding(.horizontal, 14).frame(height: 36).background(isEnabled ? Color.ink : .mid, in: .capsule).contentShape(.capsule)
    }
}

/// Says that something is saved without showing it, with a menu to replace or remove it.
struct SavedMenu: View {
    var title = Text("Saved")
    let replace: () -> Void
    let remove: () -> Void

    var body: some View {
        Menu {
            RowAction("Replace", .pencil, action: replace)
            RowAction("Remove", .trash, role: .destructive, action: remove)
        } label: {
            HStack(spacing: 5) {
                title.lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(.muted).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// How a check went, under the cards. A ring turns while it runs.
struct CheckResult: View {
    let isChecking: Bool
    let text: String?

    var body: some View {
        if isChecking {
            TurningRing().padding(.vertical, 8)
        } else if let text {
            Text(text).font(.system(size: 15)).foregroundStyle(.ink).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
        }
    }
}

extension URL {
    /// An address that the user typed. Only https, because keys go there.
    init?(typed text: String) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.lowercased() == "https",
              url.host()?.isEmpty == false else { return nil }
        self = url
    }
}

/// What to tell the user about an error. Nil when they stopped it themselves.
func plainText(_ error: any Error) -> String? {
    switch error {
    case is CancellationError, TransbayAccounts.Failure.cancelled: nil
    case let error as ASWebAuthenticationSessionError where error.code == .canceledLogin: nil
    case TransbayAccounts.Failure.signedOut: String(localized: "That took too long. Sign in again.")
    case TransbayAccounts.Failure.refused(let reason): reason
    case ModelError.network: String(localized: "Could not connect. Check your internet, then try again.")
    case ModelError.overloaded: String(localized: "The server is busy. Try again in a minute.")
    case ModelError.rateLimited: String(localized: "You have reached a limit. Try again later.")
    case ModelError.server(_, let message): message
    default: String(localized: "That did not work. Try again.")
    }
}
