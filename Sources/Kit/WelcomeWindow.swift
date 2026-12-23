import AppKit
import SwiftUI

/// First launch: the product doing its one thing, a line about it, the permissions it needs, and Launch
/// at login. The button, Esc and the close button all end it, and it never comes back on its own.
@MainActor
final class WelcomeWindow: NSObject, NSWindowDelegate {
    static let shared = WelcomeWindow()
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        AccessCenter.shared.refresh()
        let window = self.window ?? make()
        self.window = window
        AppWindows.shared.present(window)
        AppWindows.clearInitialFocus(window)
    }

    private func make() -> NSWindow {
        let w = AppWindows.panel(title: "Welcome to \(AppFacts.name)", content: WelcomeView { [weak self] in self?.window?.performClose(nil) })
        w.delegate = self
        return w
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        window = nil
        AppWindows.release(closing)
        // On the next turn, which never comes when the app is quitting: a first run that was cut short is
        // not finished, and shows again.
        DispatchQueue.main.async {
            LoginItem.shared.applyFirstChoice()
            Shell.host?.onboardingDone = true
            Shell.host?.welcomeFinished()
        }
    }
}

struct WelcomeView: View {
    static let width: CGFloat = 480
    static let sceneHeight: CGFloat = 176
    /// On a display with little height, such as one set to larger text, the steps matter more.
    private static var hasRoomForScene: Bool { (NSScreen.main?.visibleFrame.height ?? 900) >= 760 }
    let done: @MainActor () -> Void
    private var center = AccessCenter.shared

    init(done: @escaping @MainActor () -> Void) { self.done = done }

    var body: some View {
        VStack(spacing: 0) {
            if Self.hasRoomForScene, let scene = Shell.host?.welcomeScene {
                scene
                    .frame(width: Self.width, height: Self.sceneHeight)
                    .background(Look.surface)
                    .clipped()
                    .overlay(alignment: .bottom) { Rectangle().fill(Look.divider).frame(height: 1) }
                    .accessibilityHidden(true)
            }
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Text("Welcome to \(AppFacts.name)")
                        .font(Look.font(26, .light))
                        .foregroundStyle(Look.text)
                    Text(Shell.host?.welcomeLine ?? "")
                        .font(Look.font(14))
                        .foregroundStyle(Look.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)

                if let choices = Shell.host?.welcomeChoices { choices }
                if !center.items.isEmpty { AccessList(center.items).lookCard() }
                LoginItemRow().padding(12).lookCard()

                VStack(spacing: 10) {
                    // One accent button per surface: Allow while something is needed, this one after that.
                    PillButton(title: center.ready ? "Start Using \(AppFacts.name)" : "Finish Later", prominent: center.ready,
                               height: 36, fullWidth: true, action: done)
                        .keyboardShortcut(.defaultAction)
                    Text("Open \(AppFacts.name) again at any time for its settings.")
                        .font(Look.font(12))
                        .foregroundStyle(Look.tertiary)
                }
            }
            .padding(24)
        }
        .frame(width: Self.width)
        .animation(Look.settle, value: center.ready)
    }
}

// MARK: - About

/// About, from the app menu and the menu bar icon.
@MainActor
final class AboutWindow: NSObject, NSWindowDelegate {
    static let shared = AboutWindow()
    private var window: NSWindow?

    func show() {
        let window = self.window ?? make()
        self.window = window
        AppWindows.shared.present(window)
        AppWindows.clearInitialFocus(window)
    }

    private func make() -> NSWindow {
        let w = AppWindows.panel(title: "About \(AppFacts.name)", content: AboutView())
        w.delegate = self
        return w
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        window = nil
        AppWindows.release(closing)
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 104, height: 104)
                .accessibilityHidden(true)
                .padding(.bottom, 4)
            Text(AppFacts.name).font(Look.font(26, .light)).foregroundStyle(Look.text)
            Text(AppFacts.versionLine).font(Look.font(12)).foregroundStyle(Look.secondary).textSelection(.enabled)
            Text(Shell.host?.tagline ?? "")
                .font(Look.font(13))
                .foregroundStyle(Look.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            HStack(spacing: 8) {
                if let url = AppFacts.websiteURL { PillButton(title: "Website") { NSWorkspace.shared.open(url) } }
                if let url = AppFacts.sourceURL { PillButton(title: "Source Code") { NSWorkspace.shared.open(url) } }
            }
            .padding(.top, 12)
            Text(AppFacts.copyright)
                .font(Look.font(11))
                .foregroundStyle(Look.tertiary)
                .padding(.top, 12)
        }
        .padding(.horizontal, 32)
        .padding(.top, 36)
        .padding(.bottom, 26)
        .frame(width: 340)
    }
}
