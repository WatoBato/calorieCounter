import CalorieCore
import SwiftUI

@main
struct TareApp: App {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var phase

    init() {
        let model = AppModel.forLaunch()
        _model = State(initialValue: model)
        Background.register(model)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(model.settings.look == .automatic ? nil : model.settings.look == .dark ? .dark : .light)
                .onOpenURL { url in
                    #if DEBUG
                    if CommandLine.arguments.contains("-sample") { return model.go(to: url.host() ?? "") }
                    #endif
                    DeepLink(url).map(model.open)
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in model.wake() }
        }
        .onChange(of: phase, initial: true) { _, phase in if phase == .active { model.wake() } }
    }
}

extension AppModel {
    /// The real diary, or sample data when a test or a preview asks for it with `-sample`.
    static func forLaunch() -> AppModel {
        #if DEBUG
        if CommandLine.arguments.contains("-sample") || CommandLine.arguments.contains("-empty") { return .sample(arguments: CommandLine.arguments) }
        #endif
        return AppModel(folder: SharedFolder.url.appending(path: "diary"))
    }
}
