import AppKit
import Security

/// An app opened from its disk image or the Downloads folder works until the image is ejected or the file
/// moves, and then loses its permissions and its login item. So the first open there offers to
/// move the app to Applications and carries on from the new place.
@MainActor
enum Relocate {
    private static let declinedKey = "moveDeclinedAt"

    /// True when the app moved: this copy is about to end and nothing else should start.
    static func offerIfNeeded() -> Bool {
        let here = Bundle.main.bundleURL.standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let temporary = ["/Volumes/", "/var/folders/", "/private/var/folders/", "\(home)/Downloads/", "\(home)/Desktop/"]
        let translocated = here.path.contains("/AppTranslocation/")
        guard translocated || temporary.contains(where: here.path.hasPrefix) else { return false }
        // Asked once per place. A translocated path is new every time and says nothing.
        guard translocated || UserDefaults.standard.string(forKey: declinedKey) != here.path else { return false }

        let alert = NSAlert()
        alert.messageText = "Move \(AppFacts.name) to Applications?"
        alert.informativeText = "\(AppFacts.name) keeps its permissions and opens at login only when it stays in one place."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        NSApp.setActivationPolicy(.regular)
        let move = ask(alert) == .alertFirstButtonReturn
        NSApp.setActivationPolicy(.accessory)
        guard move else {
            UserDefaults.standard.set(here.path, forKey: declinedKey)
            return false
        }
        do {
            // Nothing else of the app has started here, so a copy that cannot be opened leaves too. Staying
            // would be an app with no window that turns away every later launch.
            Launch.carryOn(from: try install(from: here)) { apologize($0); NSApp.terminate(nil) }
            return true
        } catch {
            apologize(error)
            return false
        }
    }

    /// Shows a question while the app is still launching. macOS gives the front to nobody until the launch
    /// is done, so the question comes forward once it is up.
    private static func ask(_ alert: NSAlert) -> NSApplication.ModalResponse {
        let forward = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !NSApp.isActive || !alert.window.isKeyWindow else { return }
                NSApp.activate(ignoringOtherApps: true)
                alert.window.orderFrontRegardless()
                alert.window.makeKey()
            }
        }
        RunLoop.main.add(forward, forMode: .modalPanel)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { forward.invalidate() }
        defer { forward.invalidate() }
        return alert.runModal()
    }

    private static func apologize(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = "\(AppFacts.name) could not be moved"
        alert.informativeText = "Drag it to the Applications folder in Finder, then open it from there. (\(error.localizedDescription))"
        _ = ask(alert)
    }

    private struct Refusal: LocalizedError {
        let errorDescription: String?
    }

    /// Copies next to the target first and then swaps, so a failed copy never replaces a good one. What was
    /// there before goes to the Trash, and only an older copy of this same app is ever replaced.
    private static func install(from source: URL) throws -> URL {
        let files = FileManager.default
        let shared = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let folder = files.isWritableFile(atPath: shared.path) ? shared : files.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // The app's own name, whatever a second download was called.
        let target = folder.appendingPathComponent("\(AppFacts.name).app", isDirectory: true)
        let exists = files.fileExists(atPath: target.path)
        if exists {
            guard Launch.info(at: target)?["CFBundleIdentifier"] as? String == AppFacts.bundleID else {
                throw Refusal(errorDescription: "Another app called \(AppFacts.name) is already there.")
            }
            if let there = Launch.build(at: target), let ours = Int(AppFacts.build), there > ours {
                throw Refusal(errorDescription: "A newer \(AppFacts.name) is already there.")
            }
        }
        let staged = folder.appendingPathComponent(".\(AppFacts.name).app.installing", isDirectory: true)
        try? files.removeItem(at: staged)
        defer { try? files.removeItem(at: staged) }
        try files.copyItem(at: source, to: staged)
        guard isThisApp(staged) else { throw Refusal(errorDescription: "The copy is not the \(AppFacts.name) that is running.") }
        clearQuarantine(staged)
        var old: NSURL?
        if exists { try files.trashItem(at: target, resultingItemURL: &old) }
        do {
            try files.moveItem(at: staged, to: target)
        } catch {
            if let old = old as URL? { try? files.moveItem(at: old, to: target) }
            throw error
        }
        return target
    }

    /// Whether an app on disk is whole and signed as the running one is. Only then is it the app the user
    /// confirmed by opening it.
    private static func isThisApp(_ app: URL) -> Bool {
        var running: SecCode?, own: SecStaticCode?, identity: SecRequirement?, copy: SecStaticCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &own) == errSecSuccess, let own,
              SecCodeCopyDesignatedRequirement(own, [], &identity) == errSecSuccess, let identity,
              // The identity is read from disk, so the running process has to match it too: a file swapped since
              // the launch does not vouch for itself.
              SecCodeCheckValidity(running, [], identity) == errSecSuccess,
              SecStaticCodeCreateWithPath(app as CFURL, [], &copy) == errSecSuccess, let copy else { return false }
        let whole = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
        return SecStaticCodeCheckValidity(copy, whole, identity) == errSecSuccess
    }

    /// The user has already confirmed this exact app by opening it. Left on the copy, the download mark makes
    /// macOS judge it again and run it from a random hidden path, where permissions and the login item get lost.
    private static func clearQuarantine(_ app: URL) {
        let name = "com.apple.quarantine"
        removexattr(app.path, name, XATTR_NOFOLLOW)
        guard let inside = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil) else { return }
        for case let file as URL in inside { removexattr(file.path, name, XATTR_NOFOLLOW) }
    }
}
