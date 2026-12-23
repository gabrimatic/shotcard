import AppIntents

/// Pauses or resumes Shotcard. Compiled into both the app and the Control Center extension,
/// so the control can name it, but it runs only inside the Shotcard app: the extension has
/// no way to change Shotcard, and no other process can send it a pause or resume.
struct ToggleShotcardIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Shotcard"
    static let description = IntentDescription("Pauses Shotcard when it is on, and resumes it when it is paused.")

    /// Run in the main app only, never in an extension.
    @available(macOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        #if SHOTCARD_APP
        AppSettings.shared.paused.toggle()
        return .result(dialog: AppSettings.shared.paused ? "Shotcard is paused." : "Shotcard is on.")
        #else
        // Unreachable: the system runs this intent in the app. If it ever lands here, change nothing.
        return .result(dialog: "Open Shotcard to pause or resume it.")
        #endif
    }
}
