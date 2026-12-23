import AppKit
import SwiftUI

/// One pane of Settings.
struct SettingsPage: Identifiable {
    let id: String
    let title: String
    let symbol: String
    /// Starts a named group in the sidebar.
    var section: String?
    /// A dot beside the title: filled when on, a ring when off. Nil for no dot.
    var isOn: (@MainActor () -> Bool)?
    /// A mark in place of the dot while something on the pane waits for the user.
    var needsYou: (@MainActor () -> Bool)?
    let content: @MainActor () -> AnyView

    init<Content: View>(_ id: String, _ title: String, symbol: String, section: String? = nil, isOn: (@MainActor () -> Bool)? = nil,
                        needsYou: (@MainActor () -> Bool)? = nil, @ViewBuilder content: @escaping @MainActor () -> Content) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.section = section
        self.isOn = isOn
        self.needsYou = needsYou
        self.content = { AnyView(content()) }
    }

    static let permissionsID = "permissions"
    static let aboutID = "about"

    /// The permissions pane every app has: the live list and the way back to the welcome window.
    static func permissions(note: String) -> SettingsPage {
        SettingsPage(permissionsID, "Permissions", symbol: "hand.raised", needsYou: { !AccessCenter.shared.ready }) { PermissionsPane(note: note) }
    }

    static var about: SettingsPage { SettingsPage(aboutID, "About", symbol: "info.circle") { AboutPane() } }
}

/// Which pane shows. The window comes back to the one it was left on.
@MainActor @Observable
final class SettingsNavigation {
    private static let key = "settingsPage"
    fileprivate(set) var pages: [SettingsPage] = []
    var page: String {
        didSet {
            guard page != oldValue else { return }
            UserDefaults.standard.set(page, forKey: Self.key)
            onChange?()
        }
    }
    @ObservationIgnored fileprivate var onChange: (() -> Void)?

    init() { page = UserDefaults.standard.string(forKey: Self.key) ?? "" }

    var current: SettingsPage? { pages.first { $0.id == page } ?? pages.first }

    func move(_ step: Int) {
        guard let current, let index = pages.firstIndex(where: { $0.id == current.id }) else { return }
        page = pages[min(max(index + step, 0), pages.count - 1)].id
    }
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    let navigation = SettingsNavigation()
    /// The smallest the content may be: the sidebar and a pane with every row in view.
    var minimum = NSSize(width: 700, height: 500)
    var initial = NSSize(width: 740, height: 560)

    private static let frameName = "\(AppFacts.name)Settings"

    var isVisible: Bool { window?.isVisible ?? false }

    func show(page: String? = nil) {
        navigation.pages = Shell.host?.pages ?? []
        if let page { navigation.page = page }
        let window = self.window ?? make()
        self.window = window
        window.title = navigation.current?.title ?? AppFacts.name
        AppWindows.shared.present(window)
        AppWindows.clearInitialFocus(window)
    }

    private func make() -> NSWindow {
        let hosting = NSHostingController(rootView: SettingsView(navigation: navigation))
        hosting.sizingOptions = []
        let w = NSWindow(contentViewController: hosting)
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        let toolbar = NSToolbar(identifier: "Settings")
        toolbar.displayMode = .iconOnly
        w.toolbar = toolbar
        w.toolbarStyle = .unified
        w.backgroundColor = Look.groundNS
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentMinSize = minimum
        w.setContentSize(initial)
        w.center()
        w.setFrameAutosaveName(Self.frameName)
        // A remembered frame is never smaller than the minimum, and never off every display.
        var frame = w.frame
        let least = w.frameRect(forContentRect: NSRect(origin: .zero, size: minimum)).size
        let top = frame.maxY
        frame.size = NSSize(width: max(frame.width, least.width), height: max(frame.height, least.height))
        frame.origin.y = top - frame.height
        if let area = NSScreen.screens.first(where: { $0.visibleFrame.intersects(frame) })?.visibleFrame {
            frame.origin.x = min(max(frame.minX, area.minX), max(area.maxX - frame.width, area.minX))
            frame.origin.y = min(max(frame.minY, area.minY), max(area.maxY - frame.height, area.minY))
            w.setFrame(frame, display: false)
        } else {
            w.setFrame(frame, display: false)
            w.center()
        }
        // The title follows the pane, as in System Settings.
        navigation.onChange = { [weak w, weak self] in
            guard let w else { return }
            w.title = self?.navigation.current?.title ?? AppFacts.name
            AppWindows.clearInitialFocus(w)
        }
        return w
    }

    /// Holds a drag on the window's edge at the minimum. SwiftUI resets `contentMinSize`.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let least = sender.frameRect(forContentRect: NSRect(origin: .zero, size: minimum)).size
        return NSSize(width: max(frameSize.width, least.width), height: max(frameSize.height, least.height))
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        // The closed window lives on for a moment. It gives the saved frame's name back now, so a window
        // opened in that time comes back where this one was.
        closing.saveFrame(usingName: Self.frameName)
        closing.setFrameAutosaveName("")
        window = nil
        AppWindows.release(closing)
    }
}

// MARK: - The window

/// A flat sidebar of panes, a hairline, and the pane beside it under its title.
struct SettingsView: View {
    let navigation: SettingsNavigation

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(navigation: navigation).frame(width: 208)
            Rectangle().fill(Look.divider).frame(width: 1)
            ZStack {
                if let page = navigation.current {
                    page.content()
                        .font(Look.font(13))
                        .foregroundStyle(Look.text)
                        .scrollEdgeEffectStyle(.soft, for: .top)
                        // The pane's title in the toolbar's row. Content scrolling under it fades out.
                        .safeAreaBar(edge: .top, spacing: 0) {
                            Text(page.title)
                                .font(Look.font(22, .light))
                                .foregroundStyle(Look.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 30)
                                .frame(height: 56)
                                .accessibilityAddTraits(.isHeader)
                        }
                        .id(page.id)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: Look.reduceMotion ? 0 : 6)), removal: .identity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: 0.2), value: navigation.current?.id)
        }
        .background(Look.ground)
        .tint(Look.accent)
        .ignoresSafeArea()
    }
}

private struct Sidebar: View {
    let navigation: SettingsNavigation
    @Namespace private var selection
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(navigation.pages) { page in
                if let section = page.section {
                    if section.isEmpty {
                        Spacer().frame(height: 14)
                    } else {
                        Text(section)
                            .font(Look.font(11, .medium))
                            .foregroundStyle(Look.tertiary)
                            .padding(.horizontal, 10)
                            .padding(.top, 14)
                            .padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                SidebarRow(page: page, selected: navigation.current?.id == page.id, focused: focused, selection: selection) {
                    navigation.page = page.id
                }
            }
            Spacer(minLength: 0)
        }
        .animation(Look.settle, value: navigation.current?.id)
        .padding(.horizontal, 10)
        // Below the window's buttons.
        .padding(.top, 52)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings sections")
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.upArrow) { navigation.move(-1); return .handled }
        .onKeyPress(.downArrow) { navigation.move(1); return .handled }
    }
}

private struct SidebarRow: View {
    let page: SettingsPage
    let selected: Bool
    let focused: Bool
    let selection: Namespace.ID
    let select: () -> Void
    @State private var hovering = false
    private var waiting: Bool { page.needsYou?() ?? false }

    var body: some View {
        Button(action: select) {
            HStack(spacing: 10) {
                Image(systemName: page.symbol)
                    .font(.system(size: 14))
                    .frame(width: 20)
                Text(page.title).font(Look.font(13, .medium)).lineLimit(1)
                Spacer(minLength: 0)
                if waiting {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Look.text)
                        .accessibilityHidden(true)
                } else if let isOn = page.isOn?() {
                    Circle()
                        .fill(isOn ? Look.text : .clear)
                        .overlay(Circle().strokeBorder(Look.text.opacity(isOn ? 0 : 0.45), lineWidth: 1))
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(selected ? Look.text : Look.secondary)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background {
                let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                ZStack {
                    if hovering, !selected { shape.fill(Look.surface) }
                    if selected {
                        shape.fill(Look.accent.opacity(0.34))
                            .overlay { if focused { shape.strokeBorder(Look.accent, lineWidth: 1.5) } }
                            .matchedGeometryEffect(id: "selection", in: selection)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(page.title)
        .accessibilityValue(waiting ? "Needs your permission" : page.isOn.map { $0() ? "On" : "Off" } ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Pieces for panes

/// A pane's grouped form on the ground, its groups a faint fill, in the palette and Plex.
struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content.listRowBackground(Look.surface).listRowSeparatorTint(Look.divider) }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Look.ground)
    }
}

extension View {
    /// A line of help under a group: quiet.
    func footnote() -> some View {
        font(Look.font(12)).foregroundStyle(Look.secondary).fixedSize(horizontal: false, vertical: true)
    }

    /// The words above a group.
    func groupTitle() -> some View {
        font(Look.font(12, .medium)).foregroundStyle(Look.secondary)
    }
}

/// A row's title with a line of help under it.
struct RowLabel: View {
    let title: String
    let detail: String?

    init(_ title: String, _ detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(Look.text)
            if let detail {
                Text(detail).font(Look.font(12)).foregroundStyle(Look.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct PermissionsPane: View {
    let note: String
    private var center = AccessCenter.shared

    init(note: String) { self.note = note }

    var body: some View {
        SettingsForm {
            Section {
                AccessList(center.items, inset: 0)
            } footer: {
                Text(note).footnote()
            }
            Section {
                LabeledContent {
                    PillButton(title: "Show Again") { WelcomeWindow.shared.show() }
                } label: {
                    RowLabel("Welcome window", "The first steps, once more.")
                }
            }
        }
    }
}

private struct AboutPane: View {
    var body: some View {
        SettingsForm {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 72, height: 72)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(AppFacts.name).font(Look.font(22, .light))
                        Text(Shell.host?.tagline ?? "").foregroundStyle(Look.secondary)
                        Text(AppFacts.versionLine).font(Look.font(12)).foregroundStyle(Look.secondary).textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            }
            if let tips = Shell.host?.tips, !tips.isEmpty {
                Section {
                    ForEach(tips) { tip in
                        LabeledContent {
                            Text(tip.how).foregroundStyle(Look.secondary).multilineTextAlignment(.trailing)
                        } label: {
                            Text(tip.what)
                        }
                    }
                } header: {
                    Text("Using \(AppFacts.name)").groupTitle()
                }
            }
            Section {
                AboutLinks()
            } footer: {
                Text("\(AppFacts.copyright). Free and open source under the MIT License. Set in IBM Plex Sans.").footnote()
            }
        }
    }
}

/// The app's pages on the web, opened in the browser. The app itself never uses the network for them.
struct AboutLinks: View {
    var body: some View {
        HStack(spacing: 8) {
            link("Website", AppFacts.websiteURL)
            link("Source Code", AppFacts.sourceURL)
            link("Report a Problem", AppFacts.issuesURL)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func link(_ title: String, _ url: URL?) -> some View {
        if let url { PillButton(title: title) { NSWorkspace.shared.open(url) } }
    }
}
