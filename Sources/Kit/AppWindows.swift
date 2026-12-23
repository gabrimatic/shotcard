import AppKit
import Darwin
import SwiftUI

/// Shows the app's windows the way any Mac app does.
///
/// A menu bar app runs as an accessory: no Dock icon, no menu bar, nothing in Command-Tab. That is right
/// while it has no window, and wrong the moment it has one, because a window that slips behind another
/// app cannot be found again, and macOS may refuse to bring it forward at all. So the app is a regular
/// app for as long as one of its windows is open, and goes back to being quiet when the last one closes.
@MainActor
final class AppWindows {
    static let shared = AppWindows()

    private var open: [NSWindow] = []
    private var tokens: [ObjectIdentifier: NSObjectProtocol] = [:]
    private var guiding: Task<Void, Never>?
    private let log = AppFacts.log("windows")

    var anyOpen: Bool { !open.isEmpty }
    /// Told whenever the first window opens or the last one closes.
    var onChange: ((Bool) -> Void)?

    // MARK: Showing

    /// Puts a window in front with the keyboard, from any state: new, covered, minimized, or on another Space.
    func present(_ window: NSWindow) {
        track(window)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.collectionBehavior.insert(.moveToActiveSpace)
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        front(window)
        // macOS settles the change to a regular app over the next moments and can hand the front back
        // to the app that had it. Look again, and only then.
        Task { @MainActor [weak self, weak window] in
            for wait in [80, 220, 500] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard let self, let window, window.isVisible, self.guiding == nil else { return }
                if NSApp.isActive, window.isKeyWindow || NSApp.modalWindow != nil || window.attachedSheet != nil { return }
                self.front(window)
            }
        }
    }

    /// `NSApp.activate()` only asks, and macOS turns it down unless the user has just touched this app.
    /// Every caller here is answering the user, so this insists.
    private func front(_ window: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }

    private func track(_ window: NSWindow) {
        guard !open.contains(where: { $0 === window }) else { return }
        let first = open.isEmpty
        open.append(window)
        let id = ObjectIdentifier(window)
        tokens[id] = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closed(id) }
        }
        if first { onChange?(true) }
    }

    private func closed(_ id: ObjectIdentifier) {
        if let token = tokens.removeValue(forKey: id) { NotificationCenter.default.removeObserver(token) }
        open.removeAll { ObjectIdentifier($0) == id }
        guard open.isEmpty else { return }
        stopGuiding()
        // On the next turn, so a window that opens as this one closes keeps the app regular.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.open.isEmpty else { return }
            // Going back to an accessory hands the front to the app the user came from.
            NSApp.setActivationPolicy(.accessory)
            self.onChange?(false)
        }
    }

    /// Brings back whatever window the user had, from behind other apps or out of the Dock. False when none is open.
    func presentFront() -> Bool {
        let front = NSApp.orderedWindows.first { window in open.contains { $0 === window } } ?? open.last
        guard let front else { return false }
        present(front)
        return true
    }

    // MARK: Beside System Settings

    private static let systemSettings = "com.apple.systempreferences"
    static var systemSettingsIsFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == systemSettings }
    private var guided: (window: NSWindow, level: NSWindow.Level, behavior: NSWindow.CollectionBehavior)?

    /// While the user flips a switch in System Settings, keeps this app's window in view beside it, so the
    /// steps stay readable and the check mark is seen the moment it lands. `finished` says when it is over.
    func guide(until finished: @escaping @MainActor () -> Bool) {
        // One guide at a time: a new question takes over from an earlier one.
        stopGuiding()
        guard let window = NSApp.orderedWindows.first(where: { window in window.isVisible && open.contains { $0 === window } }) else { return }
        guided = (window, window.level, window.collectionBehavior)
        window.level = .floating
        // In Stage Manager a window of an app that is not in front goes to the strip; this one stays.
        window.collectionBehavior.insert(.canJoinAllApplications)
        guiding = Task { @MainActor [weak self, weak window] in
            var placed = false, sawSettings = false
            // Long enough to find the switch and sign in; after that the window is an ordinary one again.
            for _ in 0..<1_000 {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self else { return }
                // Closed, minimized or hidden meanwhile: it is an ordinary window again.
                guard let window, window.isVisible else { return self.stopGuiding() }
                if finished() { break }
                if let settingsFrame = Self.frontWindow(of: Self.systemSettings) {
                    sawSettings = true
                    if !placed { placed = true; self.moveBeside(settingsFrame, window) }
                    // Stage Manager can still put it in the strip when stages change.
                    if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.systemSettings, !window.occlusionState.contains(.visible) {
                        window.orderFrontRegardless()
                    }
                } else if sawSettings {
                    AccessCenter.shared.gaveUp()
                    break
                }
            }
            guard !Task.isCancelled, let self else { return }
            let done = finished()
            self.stopGuiding()
            if done, let window, window.isVisible { self.present(window) }
        }
    }

    func stopGuiding() {
        guiding?.cancel()
        guiding = nil
        if let guided {
            guided.window.level = guided.level
            guided.window.collectionBehavior = guided.behavior
        }
        guided = nil
    }

    /// Moves a window off another one, to the side with more room. A window that is already clear stays put.
    private func moveBeside(_ other: CGRect, _ window: NSWindow) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(other) }) ?? window.screen else { return }
        let area = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        var frame = window.frame
        guard frame.intersects(other) || !area.intersects(frame) else { return }
        let right = area.maxX - other.maxX, left = other.minX - area.minX
        frame.origin.x = right >= left ? min(other.maxX + 12, area.maxX - frame.width) : max(other.minX - 12 - frame.width, area.minX)
        frame.origin.y = min(max(other.maxY - frame.height, area.minY), area.maxY - frame.height)
        window.setFrame(frame, display: true, animate: !Look.reduceMotion)
    }

    /// The front window of an app, in Cocoa coordinates. Window frames are readable without any permission.
    private static func frontWindow(of bundleID: String) -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for entry in list where entry[kCGWindowOwnerPID as String] as? pid_t == pid && entry[kCGWindowLayer as String] as? Int == 0 {
            guard let raw = entry[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: raw),
                  bounds.width > 300, bounds.height > 300 else { continue }
            let height = NSScreen.screens.first?.frame.height ?? 0
            return CGRect(x: bounds.minX, y: height - bounds.maxY, width: bounds.width, height: bounds.height)
        }
        return nil
    }

    // MARK: Building

    /// A titled window that is exactly as large as its content and follows it, with only a close button.
    /// Esc closes it. For the welcome and About windows.
    static func panel<Content: View>(title: String, content: Content) -> NSWindow {
        let hosting = NSHostingController(rootView: content.background(Look.ground).tint(Look.accent))
        hosting.sizingOptions = [.preferredContentSize]
        // The content runs under the title bar, and its height is its own.
        hosting.safeAreaRegions = []
        let window = EscapableWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = Look.groundNS
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        // Sized first and centred after: a window centred before it has its size lands off to the side.
        hosting.view.layoutSubtreeIfNeeded()
        let size = hosting.view.fittingSize
        if size.width > 0, size.height > 0 { window.setContentSize(size) }
        window.center()
        return window
    }

    /// Lets a closed window go entirely, so its SwiftUI tree holds no memory while the app runs.
    static func release(_ window: NSWindow) {
        window.delegate = nil
        Task { @MainActor in
            // After the close finishes, so AppKit is done with the views.
            window.contentViewController = nil
            try? await Task.sleep(for: .seconds(3))
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    /// A window opens with nothing focused, as Apple's windows do. With Full Keyboard Access on, SwiftUI
    /// puts the focus ring on the first control as the window becomes key, and Space would then flip a
    /// setting nobody chose. Tab still starts from the first control.
    static func clearInitialFocus(_ window: NSWindow) {
        // Someone moving with the keyboard keeps their place.
        guard NSApp.currentEvent?.type != .keyDown else { return }
        for delay in [0.0, 0.12, 0.35] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak window] in
                guard let window, window.isVisible, window.firstResponder !== window, !(window.firstResponder is NSText) else { return }
                window.makeFirstResponder(nil)
            }
        }
    }
}

/// A titled window that Esc closes, like a sheet.
final class EscapableWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}
