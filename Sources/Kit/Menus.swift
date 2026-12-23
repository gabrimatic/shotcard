import AppKit

/// A menu item that runs a closure.
@MainActor
final class ActionItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, symbol: String? = nil, key: String = "", modifiers: NSEvent.ModifierFlags = .command, on: Bool = false,
         _ run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        if !key.isEmpty { keyEquivalentModifierMask = modifiers }
        target = self
        state = on ? .on : .off
        if let symbol { show(symbol: symbol) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}

extension NSMenuItem {
    /// Puts a line symbol on the item. macOS 27 leaves menu images out unless an item asks for them.
    @MainActor func show(symbol name: String) {
        image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        if #available(macOS 27.0, *) { preferredImageVisibility = .visible }
    }

    /// A menu's first line: the app's name at full strength with its state under it. It is a view because
    /// macOS dims a disabled item's title whatever colour it is given.
    @MainActor static func header(state: String? = nil) -> NSMenuItem {
        let title = NSTextField(labelWithString: AppFacts.name)
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.textColor = .labelColor
        let stack = NSStackView(views: [title])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 16, bottom: 3, right: 16)
        if let state {
            let line = NSTextField(labelWithString: state)
            line.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            line.textColor = .secondaryLabelColor
            stack.addArrangedSubview(line)
        }
        stack.setFrameSize(stack.fittingSize)
        stack.autoresizingMask = [.width]
        let item = NSMenuItem(title: AppFacts.name, action: nil, keyEquivalent: "")
        item.view = stack
        return item
    }

    /// The end of every menu bar menu: Settings, About and Quit.
    @MainActor static func standardEnd() -> [NSMenuItem] {
        let quit = NSMenuItem(title: "Quit \(AppFacts.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.show(symbol: "power")
        return [
            ActionItem("Settings…", symbol: "gearshape", key: ",") { SettingsWindow.shared.show() },
            ActionItem("About \(AppFacts.name)", symbol: "info.circle") { AboutWindow.shared.show() },
            .separator(),
            quit,
        ]
    }

    /// The item a missing permission puts at the top of the menu, or nil when nothing is missing.
    @MainActor static func accessNeeded() -> NSMenuItem? {
        let center = AccessCenter.shared
        guard !center.ready else { return nil }
        return ActionItem("Finish Setup…", symbol: "exclamationmark.triangle") {
            if Shell.host?.onboardingDone == false { WelcomeWindow.shared.show() } else { SettingsWindow.shared.show(page: SettingsPage.permissionsID) }
        }
    }
}

/// The standard Mac menus, in the menu bar whenever one of the app's windows is open.
@MainActor
enum MainMenu {
    static func install() {
        let main = NSMenu()
        let window = windowMenu(), help = helpMenu(), app = appMenu()
        for menu in [app, editMenu(), window, help] {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
    }

    private static func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = modifiers }
        return item
    }

    private static let appMenuUpdater = AppMenuUpdater()

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: AppFacts.name)
        menu.delegate = appMenuUpdater
        appMenuUpdater.fill(menu)
        return menu
    }

    fileprivate static func appItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = [ActionItem("About \(AppFacts.name)") { AboutWindow.shared.show() }, .separator()]
        if let pause = Shell.host?.pause {
            items.append(ActionItem("Pause \(AppFacts.name)", on: pause.isOn()) { pause.toggle() })
        }
        items += Shell.host?.extraMenuItems ?? []
        items += [
            ActionItem("Settings…", key: ",") { SettingsWindow.shared.show() },
            .separator(),
            item("Hide \(AppFacts.name)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit \(AppFacts.name)", #selector(NSApplication.terminate(_:)), "q"),
        ]
        return items
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Undo", Selector(("undo:")), "z"))
        menu.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }

    private static func helpMenu() -> NSMenu {
        let menu = NSMenu(title: "Help")
        menu.addItem(ActionItem("Using \(AppFacts.name)", key: "?") { Shell.showHelp() })
        if let url = AppFacts.websiteURL { menu.addItem(ActionItem("\(AppFacts.name) Website") { NSWorkspace.shared.open(url) }) }
        if let url = AppFacts.issuesURL { menu.addItem(ActionItem("Report a Problem…") { NSWorkspace.shared.open(url) }) }
        return menu
    }
}

/// Fills the app menu as it opens, so Pause shows its real state.
@MainActor
private final class AppMenuUpdater: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }

    func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        MainMenu.appItems().forEach(menu.addItem)
    }
}
