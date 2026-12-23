import AppKit
import ApplicationServices
import CoreGraphics
import Observation

/// What macOS says about one permission.
enum AccessAnswer: Equatable, Sendable {
    case notAsked, refused, allowed
    /// Allowed for some apps only (macOS 27.3 and later), which is not enough here.
    case partial
}

/// The private question `TCCAccessPreflight` answers for this app: allowed, refused or never asked, live
/// and without a prompt. The public calls only tell yes from no, and the one for Screen Recording keeps
/// its first answer until the app restarts. Loaded at run time: without it the public calls decide.
enum AccessProbe {
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private static let preflight: Preflight? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW),
              let symbol = dlsym(library, "TCCAccessPreflight") else { return nil }
        return unsafeBitCast(symbol, to: Preflight.self)
    }()

    static func answer(_ service: String) -> AccessAnswer? {
        guard let preflight else { return nil }
        switch preflight("kTCCService\(service)" as CFString, nil) {
        case 0: return .allowed
        case 1: return .refused
        default: return .notAsked
        }
    }
}

/// Accessibility, which macOS 27.3 split in two: control of every app, and control of chosen apps. The
/// plain check says yes to either, so from 27.3 on this asks for every app by name.
enum AccessibilityTrust {
    /// `kAXTrustedCheckOptionTargetBundleIdentifier` with `kAXTrustedCheckTargetAllApplications`, read at run
    /// time so the app also builds with an earlier SDK. Nil before macOS 27.3.
    private static let everyApp: [String: String]? = {
        func constant(_ name: String) -> String? {
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { $0.assumingMemoryBound(to: CFString.self).pointee as String }
        }
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"), let all = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return [key: all]
    }()

    static var isScoped: Bool { everyApp != nil }

    static var answer: AccessAnswer {
        guard let everyApp else { return AXIsProcessTrusted() ? .allowed : (AccessProbe.answer("Accessibility") ?? .notAsked) }
        if AXIsProcessTrustedWithOptions(everyApp as CFDictionary) { return .allowed }
        return AXIsProcessTrusted() ? .partial : .notAsked
    }

    /// Asks macOS. Up to 27.2 it shows a prompt. From 27.3 on it shows none and lists the app under the
    /// + button in System Settings, as recently requested.
    static func ask() {
        var options: [String: Any] = everyApp ?? [:]
        // kAXTrustedCheckOptionPrompt, spelled out because the C global is not concurrency safe.
        options["AXTrustedCheckOptionPrompt"] = true
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// What System Settings calls the list.
    static var listName: String {
        if isScoped { return "System & App Protection Override" }
        if #available(macOS 27.0, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }
}

/// One permission the app uses: what it is for, where it stands, and the step that moves it forward.
/// The welcome window, Settings and the menu all read the same object, so they always agree.
@MainActor @Observable
final class AccessItem: Identifiable {
    enum State: Equatable {
        /// macOS has not been asked, or has nothing on record.
        case ask
        /// Asked just now: a prompt is up, or the user is in System Settings.
        case waiting
        /// Off in System Settings.
        case refused
        /// Allowed for some apps only.
        case partial
        /// Allowed, and it starts working after a restart of the app.
        case restart
        case allowed
    }

    nonisolated let id: String
    /// What System Settings calls it, so the words here and there match.
    let title: String
    let reason: String
    let symbol: String
    /// The app works without it, with less.
    let optional: Bool
    /// What to do in System Settings, step by step. Empty when macOS asks Allow or Don't Allow on the spot.
    let steps: [String]
    private(set) var state: State = .ask

    @ObservationIgnored private let pane: String
    /// The names `tccutil` knows the permission by.
    @ObservationIgnored private let resetNames: [String]
    /// macOS shows no prompt for this one, so asking goes straight to System Settings.
    @ObservationIgnored fileprivate let silent: Bool
    @ObservationIgnored private let answer: @MainActor () -> AccessAnswer
    @ObservationIgnored private let prompt: @MainActor () -> Void
    /// False when macOS allows it but this run of the app does not have it yet.
    @ObservationIgnored private let live: (@MainActor () -> Bool)?
    @ObservationIgnored private var waitingSince: Date?

    init(id: String, title: String, reason: String, symbol: String, optional: Bool = false, steps: [String] = [], pane: String,
         resetNames: [String] = [], silent: Bool = false, answer: @escaping @MainActor () -> AccessAnswer,
         live: (@MainActor () -> Bool)? = nil, prompt: @escaping @MainActor () -> Void) {
        self.id = id
        self.title = title
        self.reason = reason
        self.symbol = symbol
        self.optional = optional
        self.steps = steps
        self.pane = pane
        self.resetNames = resetNames
        self.silent = silent
        self.answer = answer
        self.live = live
        self.prompt = prompt
        state = read()
    }

    var isAllowed: Bool { state == .allowed }
    var isInList: Bool { !steps.isEmpty }

    private static let waitLimit: TimeInterval = 300

    private func read() -> State {
        let now = answer()
        if now == .allowed { return live?() ?? true ? .allowed : .restart }
        if now == .partial { return .partial }
        // Asked on the spot and answered no: there is nothing left to wait for.
        if now == .refused, !isInList { return .refused }
        if let waitingSince, Date.now.timeIntervalSince(waitingSince) < Self.waitLimit { return .waiting }
        return now == .refused ? .refused : .ask
    }

    /// Reads the state again. Returns whether it changed.
    @discardableResult
    fileprivate func refresh() -> Bool {
        let now = read()
        guard now != state else { return false }
        if now == .allowed || now == .restart { waitingSince = nil }
        state = now
        return true
    }

    fileprivate var isWaiting: Bool { waitingSince != nil && state == .waiting }

    fileprivate func startWaiting() {
        waitingSince = .now
        refresh()
    }

    fileprivate func stopWaiting() {
        waitingSince = nil
        refresh()
    }

    /// Asks macOS, which shows its own prompt and puts the app in the list by itself.
    ///
    /// macOS asks once and then stays silent, and an entry left by an older copy of the app shows as on
    /// and does nothing. Clearing this app's own entry first makes the request work every time.
    fileprivate func ask() async {
        startWaiting()
        for name in resetNames { await Self.clearEntry(name) }
        prompt()
        refresh()
    }

    func openPane() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private nonisolated static func clearEntry(_ service: String) async {
        let bundleID = AppFacts.bundleID
        await Task.detached(priority: .userInitiated) {
            let tool = Process()
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            tool.arguments = ["reset", service, bundleID]
            tool.standardOutput = FileHandle.nullDevice
            tool.standardError = FileHandle.nullDevice
            guard (try? tool.run()) != nil else { return }
            tool.waitUntilExit()
        }.value
    }
}

// MARK: - The permissions these apps use

extension AccessItem {
    private static var name: String { AppFacts.name }

    /// Control of every app on the Mac, by whatever name this macOS has for it.
    static func accessibility(_ reason: String, optional: Bool = false) -> AccessItem {
        AccessItem(id: "accessibility", title: AccessibilityTrust.listName, reason: reason, symbol: "accessibility", optional: optional,
                   steps: AccessibilityTrust.isScoped
                       ? ["Click **+** under the list and choose **\(name)**.", "Choose **Override System Protections** and confirm."]
                       : ["Turn on **\(name)** in the list. If it is not there, add it with **+**."],
                   pane: "Privacy_Accessibility", resetNames: AccessibilityTrust.isScoped ? ["Accessibility", "AccessibilityPerTarget"] : ["Accessibility"],
                   silent: AccessibilityTrust.isScoped, answer: { AccessibilityTrust.answer }, prompt: { AccessibilityTrust.ask() })
    }

    static func inputMonitoring(_ reason: String, optional: Bool = false) -> AccessItem {
        AccessItem(id: "inputMonitoring", title: "Input Monitoring", reason: reason, symbol: "keyboard", optional: optional,
                   steps: ["Turn on **\(name)** in the list. If it is not there, add it with **+**."], pane: "Privacy_ListenEvent", resetNames: ["ListenEvent"],
                   answer: { AccessProbe.answer("ListenEvent") ?? (CGPreflightListenEventAccess() ? .allowed : .notAsked) },
                   prompt: { _ = CGRequestListenEventAccess() })
    }

    static func screenRecording(_ reason: String, optional: Bool = false) -> AccessItem {
        AccessItem(id: "screenRecording", title: "Screen & System Audio Recording", reason: reason, symbol: "rectangle.dashed.badge.record",
                   optional: optional, steps: ["Turn on **\(name)** in the list. If it is not there, add it with **+**."], pane: "Privacy_ScreenCapture", resetNames: ["ScreenCapture"],
                   answer: { AccessProbe.answer("ScreenCapture") ?? (CGPreflightScreenCaptureAccess() ? .allowed : .notAsked) },
                   live: { CGPreflightScreenCaptureAccess() },
                   prompt: { _ = CGRequestScreenCaptureAccess() })
    }
}

// MARK: - macOS's own prompt

/// Whether macOS is showing one of its permission prompts. Window owners are readable without any permission.
@MainActor
enum SystemPrompt {
    private static let owners: Set<String> = ["universalAccessAuthWarn", "UserNotificationCenter", "UniversalAccessControl",
                                              "CoreServicesUIAgent", "SecurityAgent"]

    /// The prompts on screen now. Another app's can be among them, so compare with what was there before.
    static var windows: Set<CGWindowID> {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return Set(list.compactMap { window in
            guard let owner = window[kCGWindowOwnerName as String] as? String, owners.contains(owner) else { return nil }
            let bounds = (window[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
            guard window[kCGWindowAlpha as String] as? Double ?? 1 > 0, bounds.width > 80, bounds.height > 40 else { return nil }
            return window[kCGWindowNumber as String] as? CGWindowID
        })
    }
}

// MARK: - All of them together

/// Keeps every permission's state current. macOS announces changes to the Accessibility list, and the
/// states are read again whenever an app comes forward. Only while an answer is on its way, or a list of
/// permissions is on screen, does it look more than once a second. At rest nothing runs.
@MainActor @Observable
final class AccessCenter {
    static let shared = AccessCenter()

    private(set) var items: [AccessItem] = []
    /// Told when any state changes.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private let log = AppFacts.log("access")

    /// Every permission the app cannot do its work without.
    var ready: Bool { items.allSatisfy { $0.isAllowed || $0.optional } }
    /// The next one the app needs: the one button that is the accent on its surface. An optional one stays
    /// quiet, since the way on is already open.
    var next: AccessItem? { items.first { !$0.isAllowed && !$0.optional } }

    subscript(id: String) -> AccessItem? { items.first { $0.id == id } }

    func start(_ items: [AccessItem]) {
        self.items = items
        guard tokens.isEmpty else { return }
        tokens.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            // The database settles a moment after the notification.
            for delay in [0.3, 1.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { self?.refresh() } }
            }
        })
        tokens.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        resumeAfterRestart()
    }

    func refresh() {
        var changed = false
        for item in items where item.refresh() {
            changed = true
            log.info("\(item.id, privacy: .public) is now \(String(describing: item.state), privacy: .public)")
            if item.isAllowed { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default) }
        }
        if changed { onChange?() }
    }

    /// Asks for one permission and stays with the user until it is there.
    func request(_ item: AccessItem) {
        remember(item)
        Task {
            // One at a time: an earlier one that is still waiting is given up.
            for other in items where other.id != item.id { other.stopWaiting() }
            let earlier = SystemPrompt.windows
            await item.ask()
            if item.isAllowed { onChange?(); return }
            look()
            guard item.isInList else { return }
            // macOS shows its prompt within a moment. When it does not, System Settings is the way.
            var prompt: Set<CGWindowID> = []
            if !item.silent {
                for _ in 0..<8 where prompt.isEmpty {
                    try? await Task.sleep(for: .milliseconds(200))
                    prompt = SystemPrompt.windows.subtracting(earlier)
                }
            }
            guard item.isWaiting else { return }
            if prompt.isEmpty { item.openPane() }
            stayBeside(item)
            guard !prompt.isEmpty else { return }
            while item.isWaiting, !prompt.isDisjoint(with: SystemPrompt.windows) { try? await Task.sleep(for: .milliseconds(300)) }
            // "Open System Settings" brings it forward within a moment. Without that the answer was no.
            try? await Task.sleep(for: .seconds(2))
            if item.isWaiting, !AppWindows.systemSettingsIsFront {
                AppWindows.shared.stopGuiding()
                item.stopWaiting()
            }
        }
    }

    /// Takes the user to the list in System Settings.
    func openPane(_ item: AccessItem) {
        remember(item)
        if item.state != .partial { item.startWaiting() }
        item.openPane()
        look()
        stayBeside(item)
    }

    private func stayBeside(_ item: AccessItem) {
        AppWindows.shared.guide { item.isAllowed || item.state == .restart }
    }

    /// The user went away from System Settings without allowing it: the row offers its button again.
    func gaveUp() {
        for item in items where item.isWaiting && item.isInList { item.stopWaiting() }
    }

    // MARK: Looking

    func viewerAppeared() { viewers += 1; refresh(); look() }
    func viewerDisappeared() { viewers = max(0, viewers - 1) }

    private func look() {
        guard looking == nil else { return }
        looking = Task { @MainActor [weak self] in
            // SwiftUI does not always say that a list went with its window, so the windows are asked too.
            while let self, !Task.isCancelled, (self.viewers > 0 && AppWindows.shared.anyOpen) || self.items.contains(where: \.isWaiting) {
                try? await Task.sleep(for: .milliseconds(700))
                self.refresh()
            }
            self?.looking = nil
            if !AppWindows.shared.anyOpen { self?.viewers = 0 }
        }
    }

    // MARK: Restart

    /// macOS can close and reopen the app after a permission is switched on. The window the user was in
    /// comes back then, instead of an app that seems to have vanished.
    private static let returnKey = "access.returnTo"
    private(set) var cameBackFor: AccessItem?

    private func remember(_ item: AccessItem) {
        UserDefaults.standard.set([item.id, "\(Date.now.timeIntervalSince1970)"], forKey: Self.returnKey)
    }

    private func resumeAfterRestart() {
        guard let saved = UserDefaults.standard.stringArray(forKey: Self.returnKey), saved.count == 2 else { return }
        UserDefaults.standard.removeObject(forKey: Self.returnKey)
        guard let time = TimeInterval(saved[1]), Date.now.timeIntervalSince1970 - time < 600 else { return }
        cameBackFor = self[saved[0]]
    }

    func restart() {
        if let item = items.first(where: { $0.state == .restart }) { remember(item) }
        Launch.restart()
    }
}
