import Darwin
import AppKit
import SwiftUI

/// The About panel: icon, name, version, one line about the app and the copyright.
@MainActor
final class AboutWindowController: NSObject, NSWindowDelegate {
    static let shared = AboutWindowController()
    private var window: NSWindow?
    var windowLevel: NSWindow.Level = .normal

    static func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: AboutPanel())
        hosting.sizingOptions = [.preferredContentSize]
        let w = GuideWindow(contentViewController: hosting)
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = "About Shotcard"
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        hosting.view.layoutSubtreeIfNeeded()
        w.setContentSize(hosting.view.fittingSize)
        w.center()
        return w
    }

    /// A closed window is let go entirely, so its SwiftUI tree holds no memory while the app runs.
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        closing.delegate = nil
        window = nil
        // After the close finishes, so AppKit is done with the views.
        Task { @MainActor in
            closing.contentViewController = nil
            // SwiftUI finishes tearing the tree down over the next moments.
            try? await Task.sleep(for: .seconds(3))
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    func show() {
        if window == nil {
            let w = Self.makeWindow()
            w.level = windowLevel
            w.delegate = self
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

enum AppInfo {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "Version \(short) (\(build))"
    }

    static var copyright: String {
        Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String ?? "\u{00A9} 2026 Soroush Yousefpour"
    }

    static let tagline = "Every capture, on your clipboard."
}

/// What the About window shows.
struct AboutContent: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
                .padding(.bottom, 6)
            Text("Shotcard").font(.plex(24, .light)).foregroundStyle(Brand.text)
            Text(AppInfo.version).font(.plex(12)).foregroundStyle(Brand.textSecondary).monospacedDigit()
            Text(AppInfo.tagline)
                .font(.plex(13))
                .multilineTextAlignment(.center)
                .foregroundStyle(Brand.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            Text(AppInfo.copyright)
                .font(.plex(11))
                .foregroundStyle(Brand.textSecondary)
                .padding(.top, 10)
        }
        .accessibilityElement(children: .combine)
    }
}

struct AboutPanel: View {
    static let width: CGFloat = 340

    var body: some View {
        AboutContent()
            .padding(.horizontal, 28)
            .padding(.top, 34)
            .padding(.bottom, 28)
            .frame(width: Self.width)
            .brandWindow()
    }
}
