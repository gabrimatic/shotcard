import AppKit
import ApplicationServices
import SwiftUI

/// What an app tells the shared windows and menus about itself. The app delegate adopts it.
@MainActor
protocol ShellHost: AnyObject {
    /// One sentence for About.
    var tagline: String { get }
    /// The sentence under the welcome window's title.
    var welcomeLine: String { get }
    /// The drawing at the top of the welcome window: the product doing its one thing.
    var welcomeScene: AnyView { get }
    /// Anything the first run offers besides permissions, or nil.
    var welcomeChoices: AnyView? { get }
    /// The panes of Settings, in order.
    var pages: [SettingsPage] { get }
    /// How to use the app, for About and Help.
    var tips: [Tip] { get }
    /// The pause switch the menus carry, or nil.
    var pause: PauseSwitch? { get }
    /// The welcome window was finished.
    var onboardingDone: Bool { get set }
    /// Runs when the welcome window closes, however it was closed.
    func welcomeFinished()
    /// More items for the app menu, before Settings.
    var extraMenuItems: [NSMenuItem] { get }
}

extension ShellHost {
    var welcomeChoices: AnyView? { nil }
    var extraMenuItems: [NSMenuItem] { [] }
    func welcomeFinished() {}
}

struct Tip: Identifiable {
    let what: String
    let how: String
    var id: String { what }
}

struct PauseSwitch {
    let isOn: @MainActor () -> Bool
    let toggle: @MainActor () -> Void
}

/// The shared windows, by name.
@MainActor
enum Shell {
    private(set) static weak var host: ShellHost?

    /// Everything an app needs before its first window. Call once, at launch.
    static func start(_ host: ShellHost, access: [AccessItem]) {
        self.host = host
        NSWindow.allowsAutomaticWindowTabbing = false
        // No question to another app through Accessibility may hold this one up for long.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
        Launch.quitOnTerminate()
        Launch.returnMemorySoon()
        MainMenu.install()
        AccessCenter.shared.start(access)
        LoginItem.shared.offerOnFirstRun()
    }

    /// The window a launch shows, if any: the welcome window until it is finished, the Permissions pane
    /// when macOS restarted the app for a permission, and nothing on an ordinary launch.
    static func showAtLaunch() {
        guard let host else { return }
        if !host.onboardingDone {
            WelcomeWindow.shared.show()
        } else if AccessCenter.shared.cameBackFor != nil || !AccessCenter.shared.ready {
            SettingsWindow.shared.show(page: SettingsPage.permissionsID)
        }
    }

    /// Opening the app again from Finder, Spotlight or its Dock icon. Everything stays reachable with the
    /// menu bar icon switched off.
    static func reopen() {
        guard let host, !Launch.reopenedByIntentService else { return }
        // A click on the Dock icon arrives here too, with a window already open.
        if AppWindows.shared.presentFront() { return }
        if host.onboardingDone { SettingsWindow.shared.show() } else { WelcomeWindow.shared.show() }
    }

    static func showHelp() { SettingsWindow.shared.show(page: SettingsPage.aboutID) }
}
