import AppKit
import Observation

/// Whether Shotcard's menu bar icon is really on screen.
///
/// Since macOS 26 the system decides which apps may show a menu bar icon (System Settings >
/// Menu Bar > Allow in the Menu Bar). An app that is not allowed still gets a status item, but
/// the item's window is collapsed to zero height and nothing is drawn. Nothing tells the app,
/// so the only reliable sign is the item's window. Settings shows a notice with the way back
/// whenever the icon is missing, and opening Shotcard again always shows Settings.
@MainActor @Observable
final class MenuBarPresence {
    static let shared = MenuBarPresence()

    /// True while the icon is on a display, or until a first look says otherwise.
    private(set) var isShown = true
    /// Set once the first look has run, so the notice never flashes while the item is placed.
    private(set) var hasChecked = false
    /// False while the user has turned the icon off in Settings. Then there is no item to look at,
    /// and a missing icon is the user's choice, not something to explain.
    var iconEnabled = true
    /// Settings shows its note about a missing icon only when the icon is wanted and absent.
    var needsNote: Bool { hasChecked && iconEnabled && !isShown }

    @ObservationIgnored private weak var watched: NSWindow?
    @ObservationIgnored private var frameObservation: NSKeyValueObservation?
    @ObservationIgnored private var item: () -> NSStatusItem? = { nil }
    @ObservationIgnored private var screens: () -> [CGRect] = { NSScreen.screens.map(\.frame) }
    @ObservationIgnored var onChange: ((Bool) -> Void)?

    /// A status item window that sits on a display with the height of the menu bar. A frame
    /// of zero height (the system keeps the item out) or one off every display (a menu bar
    /// manager moved it away) is not shown.
    nonisolated static func isDisplayed(frame: CGRect?, screens: [CGRect]) -> Bool {
        guard let frame, frame.width >= 1, frame.height >= 1 else { return false }
        return screens.contains { $0.intersects(frame) }
    }

    func attach(to statusItem: @escaping () -> NSStatusItem?, screens: (() -> [CGRect])? = nil) {
        item = statusItem
        if let screens { self.screens = screens }
    }

    /// Looks at the item now and starts following its window, so a change in System Settings
    /// shows up without polling.
    func refresh() {
        guard iconEnabled else {
            watched = nil
            frameObservation = nil
            hasChecked = true
            if !isShown { isShown = true; onChange?(true) }
            return
        }
        let window = item()?.button?.window
        if window !== watched {
            watched = window
            frameObservation = window?.observe(\.frame, options: []) { [weak self] _, _ in
                Task { @MainActor in self?.refresh() }
            }
        }
        let shown = Self.isDisplayed(frame: window?.frame, screens: screens())
        hasChecked = true
        guard shown != isShown else { return }
        isShown = shown
        onChange?(shown)
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!

    static func openSystemSettings() {
        NSWorkspace.shared.open(settingsURL)
    }
}
