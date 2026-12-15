import Darwin
import AppKit
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static private(set) var shared: AppDelegate?

    let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    let cards: CardStackController
    private(set) lazy var pipeline = CapturePipeline(folder: downloads, cards: cards)
    private(set) lazy var actions = CardActions(cards: cards)
    private let settings = AppSettings.shared
    private let log = Logger(subsystem: "info.gabrimatic.shotcard", category: "app")
    private var statusItem: NSStatusItem?
    private var lastPausedState: Bool?

    init(cards: CardStackController = CardStackController()) {
        self.cards = cards
        super.init()
    }

    private var terminationSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A plain `kill` (SIGTERM) skips `applicationWillTerminate`; this turns it into a normal quit.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        term.resume()
        terminationSignal = term

        // Launch leaves freed heap behind; hand it back once everything has settled.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            malloc_zone_pressure_relief(nil, 0)
        }
        Self.shared = self
        AppMenu.install()
        observePause()
        watchMenuBarIcon()
        applyMenuBarIconSetting()
        observeMenuBarSetting()

        // Launch at login starts on: the first launch registers it, and the switch is the user's after that.
        if !settings.loginConfigured {
            if let error = LoginItem.set(true) { log.error("login item registration failed: \(error, privacy: .public)") }
            settings.loginConfigured = true
        }
        log.info("login item status: \(LoginItem.statusDescription, privacy: .public)")

        actions.install()
        pipeline.onFolderProblemChange = { [weak self] problem in
            PermissionsModel.shared.update(problem: problem)
            self?.updateIcon()
        }
        // First run: the welcome window asks for each permission itself, so macOS shows its
        // Downloads prompt from the button and not behind the window. Every later launch
        // starts watching at once.
        if settings.onboardingDone {
            beginWatching()
        } else {
            OnboardingController.shared.show()
        }
    }

    /// Starts the folder watcher. The first listing of Downloads is where macOS asks for access.
    func beginWatching() {
        pipeline.start()
    }

    /// Keeps the menu bar icon in step with Pause, the Focus filter and the control.
    func observePause() {
        withObservationTracking {
            _ = settings.effectivelyPaused
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.updateIcon()
                self?.observePause()
            }
        }
        updateIcon()
    }

    // MARK: Menu bar icon

    /// Creates the status item, or removes it, to match Settings > General > Show menu bar icon.
    /// With the icon off no item is ever created, so Shotcard takes no room next to the notch.
    private func applyMenuBarIconSetting() {
        let presence = MenuBarPresence.shared
        presence.iconEnabled = settings.showMenuBarIcon
        if settings.showMenuBarIcon {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                let menu = NSMenu()
                menu.delegate = self
                item.menu = menu
                item.autosaveName = "Shotcard"
                item.button?.setAccessibilityLabel("Shotcard")
                statusItem = item
            }
            // The system places the item a moment after it is created.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                presence.refresh()
            }
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        presence.refresh()
        updateIcon()
    }

    private func observeMenuBarSetting() {
        withObservationTracking {
            _ = settings.showMenuBarIcon
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.applyMenuBarIconSetting()
                self?.observeMenuBarSetting()
            }
        }
    }

    /// macOS decides whether an app may show a menu bar icon (System Settings > Menu Bar). When
    /// it does not, the icon is simply missing, so Settings explains how to turn it on, opens by
    /// itself once, and opens whenever Shotcard is opened again from Finder or Spotlight.
    private func watchMenuBarIcon() {
        let presence = MenuBarPresence.shared
        presence.attach(to: { [weak self] in self?.statusItem })
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { presence.refresh() }
        }
        Task { @MainActor [weak self] in
            // The system places the item a moment after it is created.
            try? await Task.sleep(for: .seconds(1.5))
            presence.refresh()
            guard let self, !presence.isShown else { return }
            self.log.info("menu bar icon is not shown: allow Shotcard in System Settings > Menu Bar")
            if !self.settings.menuBarHintShown && self.settings.onboardingDone && !OnboardingController.shared.isVisible {
                self.settings.menuBarHintShown = true
                SettingsWindowController.shared.show(pane: .general)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Running a Shortcuts action makes the system open the app in the background, and that arrives
        // as a reopen too. Nobody opened Shotcard then, so no window shows for it.
        guard !Self.reopenCameFromIntentService else { return false }
        if settings.onboardingDone { SettingsWindowController.shared.show() } else { OnboardingController.shared.show() }
        return false
    }

    /// True while the Apple event being handled was sent by `linkd`, the system service that runs App Intents.
    private static var reopenCameFromIntentService: Bool {
        let senderPID: AEKeyword = 0x7370_6964 // 'spid', keySenderPIDAttr
        guard let pid = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: senderPID)?.int32Value,
              pid > 0 else { return false }
        var name = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &name, UInt32(name.count)) > 0 else { return false }
        return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) == "linkd"
    }

    func updateIcon() {
        let paused = settings.effectivelyPaused
        // Pausing clears the screen of cards, with or without a menu bar icon.
        if paused && lastPausedState == false { cards.dismissAll() }
        lastPausedState = paused
        guard let button = statusItem?.button else { return }
        button.image = BrandMark.menuBarImage(description: paused ? "Shotcard, paused" : "Shotcard")
        button.appearsDisabled = paused
        var tip = paused ? "Shotcard is paused" : "Shotcard copies new screenshots and recordings"
        if let problem = pipeline.folderProblem { tip += ". \(problem)" }
        button.toolTip = tip
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let state: String
        if settings.paused { state = "Paused" }
        else if settings.focusPaused { state = "Paused by Focus" }
        else { state = "Copying new captures" }
        menu.addItem(.appName("Shotcard", state: state))

        if let problem = pipeline.folderProblem {
            let title = problem.hasPrefix("Waiting") ? "\(problem)…" : "\(problem). Allow…"
            menu.addItem(ActionItem(title, symbol: "exclamationmark.triangle") {
                SettingsWindowController.shared.show(pane: .permissions)
            })
        } else if !CaptureSetup.read().isReady(for: downloads) {
            menu.addItem(ActionItem("Finish Setup…", symbol: "exclamationmark.triangle") {
                SettingsWindowController.shared.show(pane: .permissions)
            })
        }
        menu.addItem(.separator())

        let pause = ActionItem("Pause Shotcard", symbol: "pause.circle") { [weak self] in self?.settings.paused.toggle() }
        pause.state = settings.paused ? .on : .off
        menu.addItem(pause)
        menu.addItem(ActionItem("Open Downloads", symbol: "folder", key: "o") { [weak self] in
            guard let self else { return }
            NSWorkspace.shared.open(self.downloads)
        })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Settings…", symbol: "gearshape", key: ",") { SettingsWindowController.shared.show() })
        menu.addItem(ActionItem("About Shotcard", symbol: "info.circle") { AboutWindowController.shared.show() })
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Shotcard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.show(symbol: "power")
        menu.addItem(quit)
    }

    // MARK: Used by Shortcuts actions

    func latestCapture(kind: CaptureKind? = nil) -> URL? {
        CaptureMatcher.latest(in: downloads, kind: kind)
    }
}
