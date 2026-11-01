import AppKit
import Observation
import ServiceManagement

/// Where one permission stands. `unknown` means macOS has not been asked yet.
enum AccessState: Equatable, Sendable {
    case unknown, waiting, denied, granted
}

/// What a permission row shows: a title, a line of help, whether it is done, and the one button
/// that moves it forward. Settings and the welcome window draw the same thing from this.
struct PermissionPresentation: Equatable {
    enum Action: Equatable { case request, openSystemSettings, openLoginItems }
    let title: String
    let detail: String
    let state: AccessState
    let buttonTitle: String?
    let action: Action?

    var isGranted: Bool { state == .granted }
}

/// Live state of the permissions Shotcard uses: the Downloads folder (Files & Folders) and the
/// login item. Nothing else is requested; Shotcard reads no screen, keys, contacts or network.
///
/// The Downloads folder has no request API. The first directory listing is what makes macOS ask,
/// so "Allow…" starts the folder watcher, and the watcher's status feeds this model: it
/// shows a check the moment access exists, with no relaunch.
@MainActor @Observable
final class PermissionsModel {
    static let shared = PermissionsModel()

    private(set) var downloads: AccessState
    private(set) var login: SMAppService.Status

    @ObservationIgnored var startWatching: () -> Void = { AppDelegate.shared?.beginWatching() }
    @ObservationIgnored var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    @ObservationIgnored var setLogin: (Bool) -> String? = { LoginItem.set($0) }
    @ObservationIgnored var readLogin: () -> SMAppService.Status = { LoginItem.status }

    init(downloads: AccessState = .unknown, login: SMAppService.Status? = nil) {
        self.downloads = downloads
        self.login = login ?? LoginItem.status
    }

    nonisolated static func state(forProblem problem: String?) -> AccessState {
        guard let problem else { return .granted }
        return problem.hasPrefix("Waiting") ? .waiting : .denied
    }

    /// Fed by the folder watcher: nil once the folder is readable, otherwise what is wrong.
    func update(problem: String?) {
        downloads = Self.state(forProblem: problem)
    }

    func refreshLogin() {
        login = readLogin()
    }

    static let filesAndFoldersURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!

    var downloadsRow: PermissionPresentation {
        switch downloads {
        case .unknown:
            return PermissionPresentation(
                title: "Downloads folder",
                detail: "Shotcard reads new captures in Downloads. macOS asks you once.",
                state: .unknown, buttonTitle: "Allow…", action: .request)
        case .waiting:
            return PermissionPresentation(
                title: "Downloads folder",
                detail: "Click Allow in the macOS dialog. This updates as soon as you do.",
                state: .waiting, buttonTitle: nil, action: nil)
        case .denied:
            return PermissionPresentation(
                title: "Downloads folder",
                detail: "Turn it on in Files & Folders. This updates by itself.",
                state: .denied, buttonTitle: "Open System Settings", action: .openSystemSettings)
        case .granted:
            return PermissionPresentation(
                title: "Downloads folder",
                detail: "Only new screenshots and recordings are touched. Other downloads never change your clipboard.",
                state: .granted, buttonTitle: nil, action: nil)
        }
    }

    var loginRow: PermissionPresentation {
        switch login {
        case .enabled:
            return PermissionPresentation(title: "Launches at login", detail: "Shotcard is ready after every restart.",
                                          state: .granted, buttonTitle: nil, action: nil)
        case .requiresApproval:
            return PermissionPresentation(
                title: "Login item needs your approval",
                detail: "Approve Shotcard in System Settings > General > Login Items.",
                state: .denied, buttonTitle: "Open Login Items", action: .openLoginItems)
        default:
            return PermissionPresentation(title: "Does not launch at login", detail: "Start Shotcard yourself after a restart, or turn this on.",
                                          state: .unknown, buttonTitle: "Turn On", action: .request)
        }
    }

    func perform(_ action: PermissionPresentation.Action, for permission: Permission) {
        switch (permission, action) {
        case (.downloads, .request): startWatching()
        case (.downloads, .openSystemSettings): openURL(Self.filesAndFoldersURL)
        case (.login, .request): _ = setLogin(true); refreshLogin()
        case (.login, .openLoginItems): LoginItem.openSettings()
        default: break
        }
    }

    enum Permission { case downloads, login }
}
