import AppIntents
import AppKit
import UniformTypeIdentifiers

/// Shotcard's actions for Shortcuts, Spotlight and Siri, plus its Focus filter. Each runs in
/// the Shotcard app on this Mac.

enum ShotcardIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notRunning
    case noCapture
    case unreadable
    case noText

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notRunning: return "Shotcard is not running."
        case .noCapture: return "There is no screenshot or recording in Downloads."
        case .unreadable: return "That file is not an image Shotcard can read."
        case .noText: return "Shotcard found no text in that image."
        }
    }
}

struct CopyLatestCaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "Copy Latest Capture"
    static let description = IntentDescription("Copies the newest screenshot or screen recording in Downloads to the clipboard.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = AppDelegate.shared else { throw ShotcardIntentError.notRunning }
        guard let url = await app.latestCapture(), let kind = CaptureMatcher.extensionKind(url) else {
            throw ShotcardIntentError.noCapture
        }
        guard await Clipboard.copy(url, kind: kind) else { throw ShotcardIntentError.unreadable }
        return .result(dialog: "Copied \(url.deletingPathExtension().lastPathComponent).")
    }
}

struct CopyTextFromImageIntent: AppIntent {
    static let title: LocalizedStringResource = "Copy Text from Image"
    static let description = IntentDescription("Reads the text in an image on this Mac, copies it and returns it. Without an image, it reads the latest screenshot.")

    @Parameter(title: "Image", supportedContentTypes: [.image])
    var image: IntentFile?

    @Parameter(title: "Copy to clipboard", default: true)
    var copy: Bool

    static var parameterSummary: some ParameterSummary { Summary("Copy text from \(\.$image)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let url: URL
        var temp: URL?
        if let image {
            if let fileURL = image.fileURL {
                url = fileURL
            } else {
                let t = FileManager.default.temporaryDirectory.appendingPathComponent("shotcard-\(UUID().uuidString)-\(image.filename)")
                try image.data.write(to: t)
                temp = t
                url = t
            }
        } else {
            guard let latest = await AppDelegate.shared?.latestCapture(kind: .image) else { throw ShotcardIntentError.noCapture }
            url = latest
        }
        defer { if let temp { try? FileManager.default.removeItem(at: temp) } }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard CaptureLoader.fullImage(url, maxPixel: 64) != nil else { throw ShotcardIntentError.unreadable }
        let result = await TextRecognizer.recognize(url: url)
        guard result.hasText else { throw ShotcardIntentError.noText }
        if copy { Clipboard.copy(text: result.text) }
        return .result(value: result.text)
    }
}

struct PinLatestScreenshotIntent: AppIntent {
    static let title: LocalizedStringResource = "Pin Latest Screenshot"
    static let description = IntentDescription("Pins the newest screenshot in Downloads above all windows.")

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let app = AppDelegate.shared else { throw ShotcardIntentError.notRunning }
        guard let url = await app.latestCapture(kind: .image) else { throw ShotcardIntentError.noCapture }
        guard await PinController.shared.pin(url: url) else { throw ShotcardIntentError.unreadable }
        return .result()
    }
}

struct SetShotcardPausedIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause or Resume Shotcard"
    static let description = IntentDescription("Pauses or resumes copying new screenshots and recordings.")

    @Parameter(title: "Paused", default: true)
    var paused: Bool

    static var parameterSummary: some ParameterSummary { Summary("Set Shotcard paused to \(\.$paused)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppSettings.shared.paused = paused
        return .result(dialog: paused ? "Shotcard is paused." : "Shotcard is on.")
    }
}

/// "Pause Shotcard" and "Resume Shotcard" say what they do whatever state Shotcard is in; only
/// "Toggle Shotcard" flips it.
struct PauseShotcardIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Shotcard"
    static let description = IntentDescription("Stops copying new screenshots and recordings until you resume.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppSettings.shared.paused = true
        return .result(dialog: "Shotcard is paused.")
    }
}

struct ResumeShotcardIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Shotcard"
    static let description = IntentDescription("Starts copying new screenshots and recordings again.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppSettings.shared.paused = false
        return .result(dialog: AppSettings.shared.focusPaused ? "Shotcard is on, but a Focus is still pausing it." : "Shotcard is on.")
    }
}

/// Pause Shotcard while a chosen Focus is on, from System Settings > Focus > Focus Filters.
struct ShotcardFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Shotcard"
    static let description: IntentDescription? = IntentDescription("Pause copying new screenshots while this Focus is on.")

    /// Nil when the Focus turns off, which resumes Shotcard.
    @Parameter(title: "Pause Shotcard")
    var pause: Bool?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: pause == true ? "Pause Shotcard" : "Keep Shotcard on")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppSettings.shared.focusPaused = pause ?? false
        return .result()
    }
}

struct ShotcardShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CopyLatestCaptureIntent(), phrases: ["Copy my latest capture with \(.applicationName)", "Copy the last screenshot with \(.applicationName)"],
                    shortTitle: "Copy Latest Capture", systemImageName: "doc.on.doc")
        AppShortcut(intent: CopyTextFromImageIntent(), phrases: ["Copy text from my screenshot with \(.applicationName)"],
                    shortTitle: "Copy Text from Image", systemImageName: "text.viewfinder")
        AppShortcut(intent: PinLatestScreenshotIntent(), phrases: ["Pin my latest screenshot with \(.applicationName)"],
                    shortTitle: "Pin Latest Screenshot", systemImageName: "pin")
        AppShortcut(intent: ToggleShotcardIntent(), phrases: ["Toggle \(.applicationName)"],
                    shortTitle: "Toggle Shotcard", systemImageName: "pause.circle")
        AppShortcut(intent: PauseShotcardIntent(), phrases: ["Pause \(.applicationName)"],
                    shortTitle: "Pause Shotcard", systemImageName: "pause.circle.fill")
        AppShortcut(intent: ResumeShotcardIntent(), phrases: ["Resume \(.applicationName)"],
                    shortTitle: "Resume Shotcard", systemImageName: "play.circle.fill")
    }
}
