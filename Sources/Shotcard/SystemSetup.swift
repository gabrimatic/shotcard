import AppKit
import Observation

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

    /// The last part of a folder's path. macOS saves to the desktop when nothing is set.
    static func folderName(_ path: String?) -> String {
        normalize(path).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Desktop"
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

/// The capture settings of macOS as they are now, for the welcome window, Settings and the menu.
@MainActor @Observable
final class CaptureSettings {
    static let shared = CaptureSettings()

    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    private(set) var now = CaptureSetup.read()
    /// Where the watch on the folder stands, for what the windows say.
    var watch = FolderStatus.idle

    /// What keeps new captures from being copied although access is allowed, or nil.
    var trouble: (title: String, detail: String)? {
        switch watch {
        case .waiting: return ("Waiting for the Downloads folder", "macOS has not opened it for Shotcard yet. If a question about Downloads is on your screen, answer it. Captures are copied from then on.")
        case .missing: return ("The Downloads folder is not there", "Shotcard looks for it every few seconds and carries on when it is back.")
        case .idle, .watching, .refused: return nil
        }
    }

    /// Everything the way Shotcard needs it.
    var isReady: Bool { now.isReady(for: folder) }
    /// Captures reach the folder Shotcard watches, with or without the floating thumbnail.
    var reachesShotcard: Bool { now.savesTo(folder) && now.savesFiles }

    /// Where captures go when they do not reach Shotcard, in one or two words.
    var destination: String {
        if let name = now.targetName { return name }
        let target = CaptureSetup.normalize(folder.path)
        let away = [now.screenshotFolder, now.recordingFolder].first { CaptureSetup.normalize($0) != target } ?? nil
        return CaptureSetup.folderName(away)
    }

    /// One line on what is in the way, or that nothing is.
    var line: String {
        if isReady { return "Captures are saved to Downloads at once. Shift-Command-3, 4 and 5 work as always." }
        if !reachesShotcard { return "macOS sends captures to \(destination) right now. Set Up saves them to Downloads, with the floating thumbnail off." }
        return "The floating thumbnail holds each capture back for a few seconds. Set Up turns it off."
    }

    func refresh() {
        let read = CaptureSetup.read()
        if read != now { now = read }
    }

    /// Runs only when the user presses Set Up.
    func setUp() {
        CaptureSetup.apply(folder: folder)
        refresh()
    }
}

/// Gifski, a separate app that turns a recording into a GIF. Shotcard only hands it the file.
@MainActor
enum GifskiLauncher {
    static var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.sindresorhus.Gifski") }
}
