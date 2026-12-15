import Darwin
import AppKit
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, cards, permissions, shortcuts, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .cards: return "Capture Card"
        case .permissions: return "Permissions"
        case .shortcuts: return "Shortcuts & Focus"
        case .about: return "About"
        }
    }

    /// One monochrome line symbol per pane, drawn in the text colour.
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .cards: return "rectangle.on.rectangle"
        case .permissions: return "hand.raised"
        case .shortcuts: return "square.stack.3d.up"
        case .about: return "info.circle"
        }
    }
}

@MainActor @Observable
final class PaneSelection {
    var pane: SettingsPane? = .general {
        didSet { if let pane { onChange?(pane) } }
    }
    @ObservationIgnored var onChange: ((SettingsPane) -> Void)?
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?
    private let selection = PaneSelection()
    var windowLevel: NSWindow.Level = .normal

    /// A closed window is let go entirely, so its SwiftUI tree holds no memory while the app runs.
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        closing.delegate = nil
        // The closed window lives on for a few seconds. It gives the saved-frame name back now, so a
        // window opened in that time can take the name and come back where this one was.
        closing.saveFrame(usingName: Self.frameName)
        closing.setFrameAutosaveName("")
        window = nil
        // After the close finishes, so AppKit is done with the views.
        Task { @MainActor in
            closing.contentViewController = nil
            // SwiftUI finishes tearing the tree down over the next moments.
            try? await Task.sleep(for: .seconds(3))
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    static let frameName = "ShotcardSettings"
    /// The smallest the content may be: the sidebar, the pane and every row in view.
    static let minContentSize = NSSize(width: 680, height: 500)

    /// Holds a drag on the window's edge at the minimum size.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let least = sender.frameRect(forContentRect: NSRect(origin: .zero, size: Self.minContentSize)).size
        return NSSize(width: max(frameSize.width, least.width), height: max(frameSize.height, least.height))
    }

    func show(pane: SettingsPane? = nil) {
        if let pane { selection.pane = pane }
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(selection: selection))
            hosting.sizingOptions = []
            let w = NSWindow(contentViewController: hosting)
            // The title follows the selected pane, as in System Settings.
            w.title = (selection.pane ?? .general).title
            selection.onChange = { [weak w] pane in w?.title = pane.title }
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.titlebarSeparatorStyle = .none
            let toolbar = NSToolbar(identifier: "ShotcardSettings")
            toolbar.displayMode = .iconOnly
            w.toolbar = toolbar
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.level = windowLevel
            w.contentMinSize = Self.minContentSize
            w.setContentSize(NSSize(width: 720, height: 540))
            w.setFrameAutosaveName(Self.frameName)
            if w.frame.origin == .zero { w.center() }
            // A remembered frame is never smaller than the minimum.
            let least = w.frameRect(forContentRect: NSRect(origin: .zero, size: Self.minContentSize)).size
            if w.frame.width < least.width || w.frame.height < least.height {
                var frame = w.frame
                let top = frame.maxY
                frame.size = NSSize(width: max(frame.width, least.width), height: max(frame.height, least.height))
                frame.origin.y = top - frame.height
                w.setFrame(frame, display: false)
            }
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// The window: a flat sidebar of panes, a hairline, and the pane beside it under its title. The same
/// layout in every one of these apps, with the ground, text and accent from the palette.
struct SettingsView: View {
    @Bindable var selection: PaneSelection

    private var pane: SettingsPane { selection.pane ?? .general }

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(selection: selection)
                .frame(width: 200)
            Rectangle().fill(Brand.divider).frame(width: 1)
            Group {
                switch pane {
                case .general: GeneralPane()
                case .cards: CardsPane()
                case .permissions: PermissionsPane()
                case .shortcuts: ShortcutsPane()
                case .about: AboutPane()
                }
            }
            .font(.plexBody)
            .scrollEdgeEffectStyle(.soft, for: .top)
            // The pane's title in the unified toolbar's row. Content scrolling under it fades out.
            .safeAreaBar(edge: .top, spacing: 0) {
                Text(pane.title)
                    .font(.plex(22, .light))
                    .foregroundStyle(Brand.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 30)
                    .frame(height: 56)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(minWidth: 460, minHeight: 500)
        }
        .background(Brand.ground)
        .tint(Brand.accent)
        .ignoresSafeArea()
    }
}

private struct SettingsSidebar: View {
    @Bindable var selection: PaneSelection
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsPane.allCases) { pane in
                SidebarRow(pane: pane, selected: selection.pane == pane) { selection.pane = pane }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        // Below the traffic lights.
        .padding(.top, 52)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings sections")
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.downArrow) { move(1) }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let all = SettingsPane.allCases
        guard let current = selection.pane, let index = all.firstIndex(of: current) else { return .ignored }
        selection.pane = all[min(max(index + step, 0), all.count - 1)]
        return .handled
    }
}

private struct SidebarRow: View {
    let pane: SettingsPane
    let selected: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 10) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: 20)
                Text(pane.title).font(.plex(13, .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? Brand.text : Brand.textSecondary)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? Brand.accent.opacity(0.34) : (hovering ? Brand.surface : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(pane.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - General

private struct GeneralPane: View {
    @Bindable private var settings = AppSettings.shared
    @State private var loginEnabled = LoginItem.isEnabled
    @State private var loginNote: String?
    private var presence = MenuBarPresence.shared

    var body: some View {
        Form {
            if presence.needsNote && !settings.menuBarNoteDismissed {
                Section { MenuBarNote(dismiss: { settings.menuBarNoteDismissed = true }).brandRow() }
            }
            Section {
                Group {
                    Toggle("Pause Shotcard", isOn: $settings.paused)
                }.brandRow()
            } footer: {
                Group {
                    if settings.focusPaused {
                        Text("A Focus filter is pausing Shotcard right now. Change it in System Settings > Focus.")
                    } else {
                        Text("While paused, new captures are saved as usual but not copied or shown.")
                    }
                }.brandNote()
            }
            Section {
                Group {
                    Toggle("Launch at login", isOn: .snapshot(loginEnabled, set: { [self] in setLogin($0) }))
                    if let loginNote {
                        LabeledContent {
                            if LoginItem.needsApproval { Button("Open Login Items") { LoginItem.openSettings() } }
                        } label: {
                            Text(loginNote).foregroundStyle(Brand.textSecondary)
                        }
                    }
                    Toggle("Haptic feedback on the trackpad", isOn: $settings.haptics)
                }.brandRow()
            } footer: {
                Group {
                    Text("A light tap when a swipe will dismiss a card, and when a pin reaches its lightest or full opacity.")
                }.brandNote()
            }
            Section {
                Group {
                    Toggle("Show menu bar icon", isOn: $settings.showMenuBarIcon)
                }.brandRow()
            } footer: {
                Group {
                    Text("Everything is in Settings too. With the icon off, open Shotcard from Finder or Spotlight to come back here.")
                }.brandNote()
            }
        }
        .brandForm()
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        loginEnabled = LoginItem.isEnabled
        loginNote = LoginItem.needsApproval ? "Approve Shotcard in System Settings > General > Login Items." : nil
    }

    private func setLogin(_ on: Bool) {
        if let error = LoginItem.set(on) {
            loginNote = "Could not change the login item: \(error)"
        } else {
            loginNote = LoginItem.needsApproval ? "Approve Shotcard in System Settings > General > Login Items." : nil
        }
        loginEnabled = LoginItem.isEnabled
    }
}

/// A quiet note, not a warning: the icon is off on purpose for many people, and Settings is the way in.
private struct MenuBarNote: View {
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(Brand.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Shotcard runs without a menu bar icon")
                Text("Open Shotcard from Finder or Spotlight to come back to these settings. Captures are copied as usual.")
                    .font(.plexCallout)
                    .foregroundStyle(Brand.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Menu Bar Settings…") { MenuBarPresence.openSystemSettings() }
                    .buttonStyle(.link)
                    .font(.plexCallout)
                    .padding(.top, 2)
            }
            Spacer(minLength: 8)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Brand.textSecondary)
            .help("Hide this note")
            .accessibilityLabel("Hide this note")
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Cards

private struct CardsPane: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section {
                Group {
                    Toggle("Show a card after each capture", isOn: $settings.showCard)
                    Picker("Keep it on screen", selection: $settings.duration) {
                        ForEach(CardDuration.allCases) { Text($0.title).tag($0) }
                    }
                    .disabled(!settings.showCard)
                    Picker("Position", selection: $settings.corner) {
                        ForEach(CardCorner.allCases) { Text($0.title).tag($0) }
                    }
                    .disabled(!settings.showCard)
                }.brandRow()
            } footer: {
                Group {
                    Text("Every capture is copied either way. The card stays while the pointer is on it. Swipe it toward the screen edge with two fingers to dismiss it, or drag it into any app.")
                }.brandNote()
            }
            Section {
                Group {
                    Toggle("Find text and QR codes in screenshots", isOn: $settings.recognizeText)
                }.brandRow()
            } footer: {
                Group {
                    Text("Adds Copy Text, Open Link for a QR code with a web address, and Live Text on pinned screenshots. Vision reads the image on this Mac; nothing leaves it.")
                }.brandNote()
            }
            Section {
                Group {
                    Toggle("Look at screenshots with Apple Intelligence", isOn: $settings.readShots)
                        .disabled(!settings.showCard || !settings.recognizeText)
                    // Naming needs the look, and the look needs a card and its text.
                    Toggle("Name screenshots by what they show", isOn: $settings.nameShots)
                        .disabled(!settings.readShots || !settings.showCard || !settings.recognizeText)
                }.brandRow()
            } footer: {
                Group {
                    Text("The model on this Mac looks at each screenshot and adds the next step to its card: Copy Code, Copy Table, Copy Total, Add to Calendar or See Fix. Names keep the date, a name you chose is never changed, and Spotlight finds a screenshot by its description. Nothing leaves this Mac.")
                }.brandNote()
            }
        }
        .brandForm()
    }
}

// MARK: - Permissions

private struct PermissionsPane: View {
    @State private var setup = CaptureSetup.read()
    private var permissions = PermissionsModel.shared

    private var downloads: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true) }
    private var downloadsRow: PermissionPresentation { permissions.downloadsRow }

    var body: some View {
        Form {
            Section {
                Group {
                    if let name = setup.targetName {
                        StatusRow(ok: false, title: "Captures go to \(name)",
                                  detail: "macOS saves no file when Save to is \(name), so Shotcard has nothing to copy. Set Up switches it to a file.")
                    }
                    folderRow("Screenshots", path: setup.screenshotFolder)
                    folderRow("Screen recordings", path: setup.recordingFolder)
                    StatusRow(ok: !setup.thumbnailOn, title: setup.thumbnailOn ? "Floating thumbnail is on" : "Floating thumbnail is off",
                              detail: setup.thumbnailOn ? "macOS holds each file back for a few seconds and shows a second preview. Shotcard needs it off." : "Captures are saved instantly.")
                    if !setup.isReady(for: downloads) {
                        StatusRow(mark: .action, title: setup.targetName != nil ? "Save captures to Downloads as files" : "Point macOS screenshots at Downloads",
                                  detail: "Also turns off the floating thumbnail.") {
                            Button("Set Up") {
                                CaptureSetup.apply(folder: downloads)
                                setup = CaptureSetup.read()
                            }
                            .buttonStyle(.glassProminent)
                        }
                    }
                }.brandRow()
            } header: {
                Group {
                    Text("macOS Screenshot Settings")
                }.brandHeader()
            } footer: {
                Text("Capturing stays with macOS: Shift-Command-3, 4 and 5, window capture and screen recording all work as usual.")
            }
            Section {
                Group {
                    PermissionRow(row: downloadsRow) { action in permissions.perform(action, for: .downloads) }
                    PermissionRow(row: permissions.loginRow) { action in permissions.perform(action, for: .login) }
                }.brandRow()
            } header: {
                Group {
                    Text("Permissions")
                }.brandHeader()
            } footer: {
                Text("Shotcard asks for nothing else: no screen recording, accessibility, input monitoring or network access.")
            }
            Section {
                Group {
                    LabeledContent {
                        Button("Show Again") { OnboardingController.shared.reset() }
                    } label: {
                        Text("Welcome window")
                        Text("Show the first-run window again.")
                    }
                }.brandRow()
            }
        }
        .brandForm()
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        setup = CaptureSetup.read()
        permissions.refreshLogin()
    }

    /// States where the captures go now; the detail says what Shotcard needs when that is not Downloads.
    private func folderRow(_ what: String, path: String?) -> some View {
        let normalized = CaptureSetup.normalize(path)
        let ok = normalized == downloads.path
        let name = normalized.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Desktop"
        return StatusRow(ok: ok, title: "\(what) save to \(name)",
                         detail: ok ? display(downloads.path) : "Shotcard watches Downloads. Set Up points macOS there.")
    }

    private func display(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

/// A permission with its live status and the one button that moves it forward.
private struct PermissionRow: View {
    let row: PermissionPresentation
    let perform: (PermissionPresentation.Action) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if row.state == .waiting {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else {
                Image(systemName: row.isGranted ? "checkmark.circle" : "exclamationmark.circle.fill")
                    .foregroundStyle(row.isGranted ? Brand.textSecondary : Brand.text)
                    .font(.system(size: 15))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                Text(row.detail).font(.plexCallout).foregroundStyle(Brand.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let title = row.buttonTitle, let action = row.action {
                Button(title) { perform(action) }
                    .actionStyle(prominent: row.state == .unknown)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue(row.isGranted ? "Allowed" : "Not allowed yet")
    }
}

/// One line of the Permissions pane: a status mark on the leading edge, a title and a line of help,
/// and optionally the one button that moves it forward. The call to action uses the same grid.
private struct StatusRow<Trailing: View>: View {
    enum Mark { case done, attention, action }
    let mark: Mark
    let title: String
    let detail: String
    @ViewBuilder var trailing: () -> Trailing

    init(ok: Bool, title: String, detail: String) where Trailing == EmptyView {
        self.init(mark: ok ? .done : .attention, title: title, detail: detail) { EmptyView() }
    }

    init(mark: Mark, title: String, detail: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.mark = mark
        self.title = title
        self.detail = detail
        self.trailing = trailing
    }

    /// A state is told by shape and weight, not by colour: a done line is a quiet outline check, a line
    /// that needs attention is a solid mark in full text colour, and the next step is the one accent.
    private var symbol: String {
        switch mark {
        case .done: return "checkmark.circle"
        case .attention: return "exclamationmark.circle.fill"
        case .action: return "arrow.right.circle.fill"
        }
    }

    private var color: Color {
        switch mark {
        case .done: return Brand.textSecondary
        case .attention: return Brand.text
        case .action: return Brand.accent
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .font(.system(size: 15))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.plexCallout).foregroundStyle(Brand.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .accessibilityElement(children: Trailing.self == EmptyView.self ? .combine : .contain)
        .accessibilityValue(mark == .done ? "Done" : (mark == .attention ? "Needs attention" : "Next step"))
    }
}

// MARK: - Shortcuts

private struct ShortcutsPane: View {
    var body: some View {
        Form {
            Section {
                Group {
                    ActionRow(symbol: "doc.on.doc", title: "Copy Latest Capture")
                    ActionRow(symbol: "text.viewfinder", title: "Copy Text from Image")
                    ActionRow(symbol: "pin", title: "Pin Latest Screenshot")
                    ActionRow(symbol: "pause.circle", title: "Pause Shotcard")
                    ActionRow(symbol: "play.circle", title: "Resume Shotcard")
                    ActionRow(symbol: "switch.2", title: "Toggle Shotcard")
                    LabeledContent("Use them in") {
                        Button("Open Shortcuts") { Self.openShortcuts() }
                    }
                }.brandRow()
            } header: {
                Group {
                    Text("Shortcuts")
                }.brandHeader()
            } footer: {
                Text("These are in the Shortcuts app, in Spotlight and through Siri. Copy Text from Image works on any picture you pass it.")
            }
            Section {
                Group {
                    LabeledContent("Focus filter") {
                        Button("Open Focus Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    LabeledContent("Control Center") {
                        Button("Open Control Center Settings") { MenuBarPresence.openSystemSettings() }
                    }
                }.brandRow()
            } header: {
                Group {
                    Text("Focus and Control Center")
                }.brandHeader()
            } footer: {
                Text("Add the Shotcard filter to a Focus to pause Shotcard while that Focus is on, for example while presenting. To add the control, open Control Center, choose Edit Controls and add Shotcard.")
            }
        }
        .brandForm()
    }

    private static func openShortcuts() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

/// An informational row: the system symbol is quiet because the row is not a control.
private struct ActionRow: View {
    let symbol: String
    let title: String

    var body: some View {
        Label { Text(title) } icon: {
            Image(systemName: symbol).foregroundStyle(Brand.textSecondary).accessibilityHidden(true)
        }
    }
}

// MARK: - About

private struct AboutPane: View {
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                        .resizable()
                        .frame(width: 64, height: 64)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Shotcard").font(.plex(22, .light))
                        Text(AppInfo.version).foregroundStyle(Brand.textSecondary)
                        Text(AppInfo.tagline).foregroundStyle(Brand.textSecondary)
                        Text(AppInfo.copyright).font(.plexCaption).foregroundStyle(Brand.textSecondary)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            Section {
                Group {
                    LabeledContent("Capture", value: "Shift-Command-3, 4 or 5")
                    LabeledContent("Paste", value: "Command-V in any app")
                    LabeledContent("Pin, mark up, copy text", value: "Point at the card")
                    LabeledContent("Dismiss a card", value: "Swipe it toward the screen edge")
                    LabeledContent("Settings", value: "Open Shotcard from Finder or Spotlight")
                }.brandRow()
            } header: {
                Group {
                    Text("Using Shotcard")
                }.brandHeader()
            }
        }
        .brandForm()
    }
}
