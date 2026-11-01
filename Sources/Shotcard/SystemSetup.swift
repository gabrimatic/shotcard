import AppKit

/// The macOS screenshot settings Shotcard depends on: captures saved to Downloads, and the
/// system's own floating thumbnail off (with it on, macOS holds each file back for about
/// five seconds and shows a second preview of the same capture).
struct CaptureSetup: Equatable, Sendable {
    var screenshotFolder: String?
    var recordingFolder: String?
    var thumbnailOn: Bool
    /// Where macOS sends a capture (Options > Save to). "file" (or unset) saves to the folder;
    /// "clipboard", "preview", "mail" and "messages" save no file, so Shotcard never sees one.
    var screenshotTarget: String = "file"
    var recordingTarget: String = "file"

    static let domain = "com.apple.screencapture"

    static func read(domain: String = domain) -> CaptureSetup {
        let d = domain as CFString
        CFPreferencesAppSynchronize(d)
        func string(_ key: String) -> String? { CFPreferencesCopyAppValue(key as CFString, d) as? String }
        let general = string("location")
        let thumb = CFPreferencesCopyAppValue("show-thumbnail" as CFString, d)
        let thumbOn = (thumb as? Bool) ?? (thumb as? NSNumber)?.boolValue ?? true
        let target = string("target")
        return CaptureSetup(screenshotFolder: string("location-screenshot") ?? general,
                            recordingFolder: string("location-screenrecording") ?? general,
                            thumbnailOn: thumbOn,
                            screenshotTarget: (string("target-screenshot") ?? target ?? "file").lowercased(),
                            recordingTarget: (string("target-screenrecording") ?? target ?? "file").lowercased())
    }

    static func normalize(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
    }

    func savesTo(_ folder: URL) -> Bool {
        let target = folder.standardizedFileURL.path
        return Self.normalize(screenshotFolder) == target && Self.normalize(recordingFolder) == target
    }

    var savesFiles: Bool { screenshotTarget == "file" && recordingTarget == "file" }

    /// Names the non-file destination ("Clipboard", "Preview"), or nil when captures are saved as files.
    var targetName: String? {
        let other = screenshotTarget != "file" ? screenshotTarget : (recordingTarget != "file" ? recordingTarget : nil)
        guard let other else { return nil }
        return other.prefix(1).uppercased() + other.dropFirst()
    }

    func isReady(for folder: URL) -> Bool { savesTo(folder) && !thumbnailOn && savesFiles }

    /// Points screenshots and recordings at `folder` and turns the floating thumbnail off.
    /// Runs only when the user presses Set Up, in the welcome window or in Settings.
    static func apply(folder: URL, domain: String = domain) {
        let d = domain as CFString
        for key in ["location", "location-screenshot", "location-screenrecording"] {
            CFPreferencesSetAppValue(key as CFString, folder.path as CFString, d)
        }
        CFPreferencesSetAppValue("show-thumbnail" as CFString, kCFBooleanFalse, d)
        // Save to a file; "target" is the key macOS reads, the others cover per-kind overrides.
        for key in ["target", "target-screenshot", "target-screenrecording"] where CFPreferencesCopyAppValue(key as CFString, d) != nil || key == "target" {
            CFPreferencesSetAppValue(key as CFString, "file" as CFString, d)
        }
        CFPreferencesAppSynchronize(d)
    }
}

@MainActor
enum GifskiLauncher {
    static let bundleID = "com.sindresorhus.Gifski"

    /// Where Gifski is, and how a file is handed to it.
    static var locate: () -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    static var hand: (URL, URL) -> Void = { file, app in
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: config)
    }

    static var appURL: URL? { locate() }
    static var isInstalled: Bool { appURL != nil }

    /// Opens the recording in Gifski. Returns false when Gifski is not installed.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        guard let app = appURL else { return false }
        hand(url, app)
        return true
    }
}
