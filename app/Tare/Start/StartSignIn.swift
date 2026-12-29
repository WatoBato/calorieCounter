import SwiftUI

/// Gets a diary back on a new phone. With one in the account, the questions are over; without one they go on, and the new diary is saved there.
struct StartSignIn: View {
    @Environment(AppModel.self) private var model
    @State private var problem: String?

    var body: some View {
        Group {
            if model.username == nil {
                SignInMenu(problem: $problem)
            } else if model.hasCopy, model.savedAt == nil, model.accountProblem == nil {
                TurningRing()
            }
        }
        .onChange(of: problem ?? model.accountProblem) { _, text in if let text { model.notice = text } }
    }
}
