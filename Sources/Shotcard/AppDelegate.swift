import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static private(set) var shared: AppDelegate?

    private let settings = AppSettings.shared
    private let captures = CaptureSettings.shared
    private let cards = CardStackController()
    private lazy var pipeline = CapturePipeline(folder: captures.folder, cards: cards)
    private lazy var actions = CardActions(cards: cards)
    private let log = AppFacts.log("app")
    private var statusItem: NSStatusItem?
    private var wasPaused = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Relocate.offerIfNeeded() { return }
        Self.shared = self
        actions.install()
        wasPaused = settings.effectivelyPaused
        pipeline.onFolderChange = { [weak self] in
            guard let self else { return }
            self.captures.watch = self.pipeline.folder
            AccessCenter.shared.refresh()
            self.updateIcon()
        }
        settings.onPauseChange = { [weak self] in self?.pauseChanged() }
        settings.onMenuBarIconChange = { [weak self] in self?.applyStatusItem() }
        settings.onCardChange = { [weak self] in self?.cards.settingsChanged() }
        AccessCenter.shared.onChange = { [weak self] in self?.updateIcon() }
        MenuBarPresence.shared.attach(to: { [weak self] in self?.statusItem })
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                MenuBarPresence.shared.refresh()
                CaptureSettings.shared.refresh()
            }
        }
        // Reads where the permission stands, which starts the watch when Downloads is allowed already.
        // Otherwise macOS asks when the user presses Allow, never behind a window at launch.
        Shell.start(self, access: [.downloads(pipeline)])
        if settings.onboardingDone, DownloadsAccess.onRecord == nil { pipeline.start() }
        applyStatusItem()
        Shell.showAtLaunch()
        explainMissingIcon()
        log.info("launched, ready: \(AccessCenter.shared.ready, privacy: .public), captures reach Downloads: \(self.captures.reachesShotcard, privacy: .public), menu bar icon: \(self.settings.showMenuBarIcon, privacy: .public)")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Shell.reopen()
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MarkupWindowController.mayQuit() ? .terminateNow : .terminateCancel
    }

    // MARK: State

    private func pauseChanged() {
        let paused = settings.effectivelyPaused
        // Pausing clears the screen of cards, with or without a menu bar icon.
        if paused, !wasPaused { cards.dismissAll() }
        wasPaused = paused
        updateIcon()
    }

    /// What Shotcard is doing, in a few words, for the menu and the icon's tooltip.
    private var stateLine: String {
        switch pipeline.folder {
        case .waiting: return "Waiting for access to Downloads"
        case .missing: return "The Downloads folder is not there"
        case .idle, .refused: if !AccessCenter.shared.ready { return "Needs access to Downloads" }
        case .watching: break
        }
        if settings.paused { return "Paused" }
        if settings.focusPaused { return "Paused by Focus" }
        if !captures.reachesShotcard { return "Captures go to \(captures.destination)" }
        return "Copying new captures"
    }

    private var isWorking: Bool { pipeline.folder == .watching && !settings.effectivelyPaused }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        button.image = BrandMark.menuBarImage(description: "Shotcard")
        button.appearsDisabled = !isWorking
        button.toolTip = "Shotcard: \(stateLine)"
        button.setAccessibilityLabel("Shotcard, \(stateLine)")
    }

    // MARK: Menu bar icon

    /// Creates the status item, or removes it, to match Settings > General > Show menu bar icon.
    /// With the icon off no item is ever created, so Shotcard takes no room next to the notch.
    private func applyStatusItem() {
        let presence = MenuBarPresence.shared
        presence.iconEnabled = settings.showMenuBarIcon
        if settings.showMenuBarIcon, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.autosaveName = "Shotcard"
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
            // The system places the item a moment after it is created.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                presence.refresh()
            }
        } else if !settings.showMenuBarIcon, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            presence.refresh()
        }
        updateIcon()
    }

    /// macOS decides whether an app may show a menu bar icon (System Settings > Menu Bar). When it does
    /// not, the icon is simply missing, so Settings opens by itself once and says how to turn it on.
    private func explainMissingIcon() {
        guard settings.showMenuBarIcon, !settings.menuBarHintShown, settings.onboardingDone else { return }
        Task { @MainActor [settings] in
            try? await Task.sleep(for: .seconds(2))
            guard MenuBarPresence.shared.needsNote, !AppWindows.shared.anyOpen else { return }
            settings.menuBarHintShown = true
            SettingsWindow.shared.show(page: PageID.general)
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        AccessCenter.shared.refresh()
        captures.refresh()
        menu.removeAllItems()
        menu.addItem(.header(state: stateLine))
        if let needed = NSMenuItem.accessNeeded() {
            menu.addItem(needed)
        } else if !captures.isReady {
            menu.addItem(ActionItem("Finish Setup…", symbol: "exclamationmark.triangle") { SettingsWindow.shared.show(page: PageID.setup) })
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("Show Latest Capture", symbol: "photo.on.rectangle") { [weak self] in self?.showLatest() })
        menu.addItem(ActionItem("Open Downloads", symbol: "folder", key: "o") { [weak self] in self?.openDownloads() })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Pause Shotcard", symbol: "pause.circle", on: settings.paused) { [settings] in settings.paused.toggle() })
        NSMenuItem.standardEnd().forEach(menu.addItem)
    }

    /// The Dock icon shows while a window is open, and offers the same things.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(ActionItem("Show Latest Capture") { [weak self] in self?.showLatest() })
        menu.addItem(ActionItem("Pause Shotcard", on: settings.paused) { [settings] in settings.paused.toggle() })
        return menu
    }

    private func openDownloads() { NSWorkspace.shared.open(captures.folder) }

    /// Brings the newest capture's card back. The problem is said in a window when there is none.
    func showLatest() {
        Task {
            do throws(CapturePipeline.LatestError) {
                try await pipeline.showLatest()
            } catch {
                let alert = NSAlert()
                alert.messageText = error == .none ? "There is no capture in Downloads yet" : "The latest capture cannot be opened"
                alert.informativeText = error == .none ? "Press Shift-Command-4 to take a screenshot." : "The file may be damaged or still being written."
                alert.layout()
                alert.window.center()
                AppWindows.shared.present(alert.window)
                alert.runModal()
                alert.window.close()
            }
        }
    }

    // MARK: Used by Shortcuts actions

    func latestCapture(kind: CaptureKind? = nil) async -> URL? {
        let folder = captures.folder
        return await Task.detached(priority: .userInitiated) { CaptureMatcher.latest(in: folder, kind: kind) }.value
    }
}

extension AppDelegate: ShellHost {
    var tagline: String { "Every capture, on your clipboard." }
    var welcomeLine: String { "Every screenshot and screen recording is on your clipboard the moment it is taken, with a card for what comes next." }
    var welcomeScene: AnyView { AnyView(ShotScene()) }
    var welcomeChoices: AnyView? { AnyView(CaptureSetupRow().padding(.horizontal, 12).lookCard()) }
    var onboardingDone: Bool {
        get { settings.onboardingDone }
        set { settings.onboardingDone = newValue }
    }
    var pause: PauseSwitch? { PauseSwitch(isOn: { [settings] in settings.paused }, toggle: { [settings] in settings.paused.toggle() }) }

    var extraMenuItems: [NSMenuItem] {
        [ActionItem("Show Latest Capture") { [weak self] in self?.showLatest() },
         ActionItem("Open Downloads") { [weak self] in self?.openDownloads() }]
    }

    /// Someone who allowed the folder and went past Set Up would take a screenshot and see nothing happen.
    func welcomeFinished() {
        captures.refresh()
        if AccessCenter.shared.ready, !captures.reachesShotcard { SettingsWindow.shared.show(page: PageID.setup) }
    }

    var tips: [Tip] {
        [Tip(what: "Take a screenshot", how: "Shift-Command-3, 4 or 5, as always"),
         Tip(what: "Paste it", how: "Command-V in any app"),
         Tip(what: "Mark it up", how: "Click its card"),
         Tip(what: "Pin it, copy its text, save it", how: "Point at its card, or right-click it"),
         Tip(what: "Put it in another app", how: "Drag its card there"),
         Tip(what: "Send the card away", how: "Swipe it to the screen edge with two fingers"),
         Tip(what: "Bring the last card back", how: "Show Latest Capture in the menu")]
    }

    var pages: [SettingsPage] {
        [SettingsPage(PageID.card, "Capture Card", symbol: "rectangle.on.rectangle", isOn: { AppSettings.shared.showCard },
                      needsYou: { AccessCenter.shared.ready && CaptureSettings.shared.trouble != nil }) { CardPane() },
         SettingsPage(PageID.setup, "Capture Setup", symbol: "camera.viewfinder", needsYou: { !CaptureSettings.shared.isReady }) { SetupPane() },
         SettingsPage(PageID.reading, "Text & Names", symbol: "text.viewfinder", isOn: { AppSettings.shared.recognizeText }) { ReadingPane() },
         SettingsPage(PageID.markup, "Annotate & Pin", symbol: "pencil.tip.crop.circle") { MarkupPane() },
         SettingsPage(PageID.shortcuts, "Shortcuts & Focus", symbol: "square.stack.3d.up") { ShortcutsPane() },
         SettingsPage(PageID.general, "General", symbol: "gearshape", section: "") { GeneralPane() },
         .permissions(note: "Shotcard makes no network requests and asks for nothing else: no screen recording, no control of other apps, no view of what you type. Everything it reads stays on this Mac."),
         .about]
    }
}

enum PageID {
    static let card = "card", setup = "setup", reading = "reading", markup = "markup", shortcuts = "shortcuts", general = "general"
}
