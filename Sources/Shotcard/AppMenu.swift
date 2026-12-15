import AppKit

/// The app's main menu, which shows while one of Shotcard's windows is in front. Windows (Settings,
/// the Markup editor, pins) need the standard key equivalents: Cmd-A/C/V/X/Z in a text field,
/// Cmd-W to close, Cmd-M to minimize, Cmd-, for Settings and Cmd-Q to quit.
@MainActor
enum AppMenu {
    private static var helpKey: Any?

    static func install() {
        let main = NSMenu()

        let appMenu = NSMenu(title: "Shotcard")
        add(appMenu, "About Shotcard", #selector(AppMenuActions.showAbout(_:)), "")
        appMenu.addItem(.separator())
        add(appMenu, "Settings…", #selector(AppMenuActions.showSettings(_:)), ",")
        appMenu.addItem(.separator())
        add(appMenu, "Hide Shotcard", #selector(NSApplication.hide(_:)), "h", target: NSApp)
        let hideOthers = add(appMenu, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", target: NSApp)
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        add(appMenu, "Show All", #selector(NSApplication.unhideAllApplications(_:)), "", target: NSApp)
        appMenu.addItem(.separator())
        add(appMenu, "Quit Shotcard", #selector(NSApplication.terminate(_:)), "q", target: NSApp)
        main.addItem(submenu: appMenu)

        let edit = NSMenu(title: "Edit")
        add(edit, "Undo", NSSelectorFromString("undo:"), "z")
        let redo = add(edit, "Redo", NSSelectorFromString("redo:"), "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        add(edit, "Cut", #selector(NSText.cut(_:)), "x")
        add(edit, "Copy", #selector(NSText.copy(_:)), "c")
        add(edit, "Paste", #selector(NSText.paste(_:)), "v")
        add(edit, "Delete", #selector(NSText.delete(_:)), "")
        add(edit, "Select All", #selector(NSText.selectAll(_:)), "a")
        main.addItem(submenu: edit)

        let window = NSMenu(title: "Window")
        add(window, "Close", #selector(NSWindow.performClose(_:)), "w")
        add(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(window, "Zoom", #selector(NSWindow.performZoom(_:)), "")
        main.addItem(submenu: window)

        let help = NSMenu(title: "Help")
        add(help, "Shotcard Help", #selector(AppMenuActions.showHelp(_:)), "?").keyEquivalentModifierMask = [.command]
        main.addItem(submenu: help)

        NSApp.mainMenu = main
        NSApp.windowsMenu = window
        NSApp.helpMenu = help

        // macOS shows no menu bar for an app without a Dock icon, and Command-? belongs to the Help menu's
        // search field, which is then never on screen. The key is taken here, while a Shotcard window has
        // the keyboard, and opens Shotcard Help.
        if helpKey == nil {
            helpKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let flags = event.modifierFlags.intersection([.command, .control, .option])
                guard flags == .command, event.charactersIgnoringModifiers == "?" else { return event }
                AppMenuActions.shared.showHelp(nil)
                return nil
            }
        }
    }

    @discardableResult
    private static func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        let own = [#selector(AppMenuActions.showAbout(_:)), #selector(AppMenuActions.showSettings(_:)), #selector(AppMenuActions.showHelp(_:))]
        item.target = target ?? (own.contains(action) ? AppMenuActions.shared : nil)
        menu.addItem(item)
        return item
    }
}

private extension NSMenu {
    func addItem(submenu: NSMenu) {
        let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}

@MainActor
final class AppMenuActions: NSObject {
    static let shared = AppMenuActions()
    @objc func showAbout(_ sender: Any?) { AboutWindowController.shared.show() }
    @objc func showSettings(_ sender: Any?) { SettingsWindowController.shared.show() }

    /// Help is the About pane: what Shotcard does and how to use it.
    @objc func showHelp(_ sender: Any?) { SettingsWindowController.shared.show(pane: .about) }
}
