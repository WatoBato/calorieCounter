import AppIntents

/// Opens the camera from Control Center. Both targets hold it: the control shows it, and iOS runs it in the app.
nonisolated struct OpenCamera: AppIntent {
    static let title: LocalizedStringResource = "Log a meal"
    static let supportedModes: IntentModes = .foreground
    /// The app sets this as it starts.
    @MainActor static var open: () -> Void = {}

    @MainActor func perform() async throws -> some IntentResult {
        Self.open()
        return .result()
    }
}
