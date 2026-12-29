import SwiftUI

/// The user's Transbay account, and the copy of the diary in it.
struct AccountView: View {
    @Environment(AppModel.self) private var model
    @State private var problem: String?
    @State private var asksAboutCopy = false

    private var isSaving: Binding<Bool> {
        Binding { model.settings.savesToAccount } set: { isOn in
            if !isOn, model.hasCopy {
                asksAboutCopy = true
            } else if isOn, model.username != nil {
                model.startSaving()
            } else {
                model.changeSettings { $0.savesToAccount = isOn }
            }
        }
    }

    var body: some View {
        SettingsPage("Account") {
            RowGroup {
                ValueRow("Transbay account") {
                    if let username = model.username { Text(username) } else { SignInMenu(problem: $problem) }
                }
                SwitchRow("Save diary to account", isOn: isSaving)
                    .disabled(model.isDeletingCopy)
                    .confirmationDialog("Keep the copy in your account?", isPresented: $asksAboutCopy, titleVisibility: .visible) {
                        Button("Keep it") { model.stopSaving() }
                        Button("Delete it", role: .destructive) { Task { await model.deleteCopy() } }
                    }
            }
            status.smallStyle().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
            if model.username != nil {
                RowGroup {
                    Button { Task { await model.signOut() } } label: { ValueRow("Sign out") { EmptyView() } }.buttonStyle(.plain)
                }
                .disabled(model.isDeletingCopy)
            }
        }
    }

    @ViewBuilder private var status: some View {
        if let problem = problem ?? model.accountProblem {
            Text(problem)
        } else if model.isDeletingCopy {
            Text("Deleting the copy")
        } else if model.settings.savesToAccount {
            if model.username == nil {
                Text("Signing in saves your diary there. Photos stay on this phone.")
            } else if let savedAt = model.savedAt {
                Text("Saved \(savedAt, format: .dateTime.hour().minute()). Photos stay on this phone.")
            } else {
                Text("Saving")
            }
        }
    }
}
