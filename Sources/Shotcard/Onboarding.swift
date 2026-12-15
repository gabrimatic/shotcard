import AppKit
import SwiftUI

/// A titled window for the welcome and About panels: Esc closes it, like a sheet.
final class GuideWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
    override var canBecomeKey: Bool { true }
}

/// The first-run welcome: one line about the app, one row per thing it needs, Launch at login
/// and Done. Each row's button triggers the real macOS request, and its status updates on its own.
@MainActor
final class OnboardingController: NSObject, NSWindowDelegate {
    static let shared = OnboardingController()
    private var window: NSWindow?
    var windowLevel: NSWindow.Level = .normal
    var startWatching: () -> Void = { AppDelegate.shared?.beginWatching() }

    var isVisible: Bool { window?.isVisible == true }

    func show() {
        if window == nil {
            let view = OnboardingView(permissions: .shared, downloads: AppDelegate.shared?.downloads ?? Self.defaultDownloads) { [weak self] in
                self?.window?.performClose(nil)
            }
            let w = Self.makeWindow(view)
            w.level = windowLevel
            w.delegate = self
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// The welcome window around a view, as tall as its content.
    static func makeWindow<Content: View>(_ view: Content) -> NSWindow {
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.preferredContentSize]
        let w = GuideWindow(contentViewController: hosting)
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = "Welcome to Shotcard"
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        hosting.view.layoutSubtreeIfNeeded()
        w.setContentSize(hosting.view.fittingSize)
        w.center()
        return w
    }

    /// Clears the flag and shows the welcome again (Settings > Permissions > Show Again).
    func reset() {
        AppSettings.shared.onboardingDone = false
        window?.close()
        window = nil
        show()
    }

    /// Done, Esc and the close button all end it the same way, and it never comes back on its own.
    func windowWillClose(_ notification: Notification) {
        AppSettings.shared.onboardingDone = true
        PermissionsModel.shared.refreshLogin()
        // A Mac that never pressed Allow still gets its watcher: macOS asks now.
        startWatching()
        window?.delegate = nil
        window = nil
    }

    private static var defaultDownloads: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    }
}

struct OnboardingView: View {
    static let width: CGFloat = 460

    var permissions: PermissionsModel
    var downloads: URL
    var onDone: () -> Void
    @State private var setup = CaptureSetup.read()
    @State private var loginEnabled = LoginItem.isEnabled
    @State private var loginNote: String?

    private var ready: Bool { permissions.downloadsRow.isGranted && setup.isReady(for: downloads) }

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                    .resizable()
                    .frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                Text("Welcome to Shotcard")
                    .font(.plex(24, .light))
                    .foregroundStyle(Brand.text)
                Text("Every screenshot and screen recording lands on your clipboard the moment it is saved.")
                    .font(.plex(13))
                    .foregroundStyle(Brand.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                downloadsRow
                Rectangle().fill(Brand.hairline).frame(height: 1).padding(.leading, 12)
                screenshotRow
            }
            .welcomeCard()

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Launch at login").font(.plex(13)).foregroundStyle(Brand.text)
                    Spacer(minLength: 8)
                    Toggle("Launch at login", isOn: .snapshot(loginEnabled, set: setLogin))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                if let loginNote {
                    Text(loginNote).font(.plex(11)).foregroundStyle(Brand.textSecondary)
                }
            }
            .padding(12)
            .welcomeCard()

            // One accent button per surface: Allow while something is open, Done once all is ready.
            PillButton(title: "Done", prominent: ready, height: 36, fullWidth: true, action: onDone)
                .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(width: Self.width)
        .brandWindow()
        .tint(Brand.accent)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            setup = .read()
            permissions.refreshLogin()
            loginEnabled = LoginItem.isEnabled
        }
    }

    private func setLogin(_ on: Bool) {
        if let error = LoginItem.set(on) {
            loginNote = "Could not change the login item: \(error)"
        } else {
            loginNote = LoginItem.needsApproval ? "Approve Shotcard in System Settings > General > Login Items." : nil
        }
        loginEnabled = LoginItem.isEnabled
    }

    // MARK: Rows

    private var downloadsRow: some View {
        let row = permissions.downloadsRow
        return OnboardingRow(symbol: "folder", title: "Downloads folder", detail: row.detail, allowed: row.isGranted) {
            if row.state == .waiting {
                ProgressView().controlSize(.small)
            } else if let title = row.buttonTitle, let action = row.action {
                PillButton(title: title, prominent: true) { permissions.perform(action, for: .downloads) }
            }
        }
    }

    private var screenshotRow: some View {
        let ready = setup.isReady(for: downloads)
        return OnboardingRow(
            symbol: "camera.viewfinder",
            title: "Captures in Downloads",
            detail: ready ? "Shift-Command-3, 4 and 5 work as always, and the floating thumbnail is off."
                          : "Shotcard needs captures saved as files in Downloads, with the floating thumbnail off.",
            allowed: ready, doneLabel: "Ready") {
            PillButton(title: "Set Up", prominent: permissions.downloadsRow.isGranted) {
                CaptureSetup.apply(folder: downloads)
                setup = .read()
            }
        }
    }
}

/// One row: what it is, a line of help, and on the title's line its status or the one button that
/// moves it forward.
struct OnboardingRow<Trailing: View>: View {
    let symbol: String
    let title: String
    let detail: String
    let allowed: Bool
    /// What the row says once it is done: a permission is allowed, a setting is ready.
    var doneLabel = "Allowed"
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(Brand.textSecondary)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 8) {
                    Text(title).font(.plex(13)).foregroundStyle(Brand.text)
                    Spacer(minLength: 8)
                    if allowed {
                        Label {
                            Text(doneLabel).foregroundStyle(Brand.text)
                        } icon: {
                            Image(systemName: "checkmark").foregroundStyle(Brand.text)
                        }
                        .font(.plex(12))
                        .fixedSize()
                        .accessibilityLabel("\(title), \(doneLabel.lowercased())")
                    } else {
                        trailing()
                    }
                }
                Text(detail)
                    .font(.plex(11))
                    .foregroundStyle(Brand.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .accessibilityElement(children: .contain)
    }
}

/// A capsule text button drawn without its own glass, so a surface never stacks glass on glass.
struct PillButton: View {
    let title: String
    let prominent: Bool
    var height: CGFloat = 26
    var fullWidth = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.plex(height > 30 ? 13 : 12, .medium))
                .padding(.horizontal, 12)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: height)
                .foregroundStyle(prominent ? Brand.ice : Brand.text)
                .background(Capsule().fill(prominent ? Brand.accent : Brand.surface))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

extension View {
    /// A flat card on the flat ground: a faint fill and a hairline.
    func welcomeCard() -> some View {
        background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Brand.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Brand.hairline, lineWidth: 1))
    }

    /// The prominent glass button for the step that is next, the plain glass button otherwise.
    @ViewBuilder func actionStyle(prominent: Bool) -> some View {
        if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
    }
}
