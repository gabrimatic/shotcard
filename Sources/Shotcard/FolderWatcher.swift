import Foundation
import Synchronization

/// Where the watch on a folder stands.
enum FolderStatus: Equatable, Sendable {
    /// Not started.
    case idle
    /// macOS is asking the user for access right now.
    case waiting
    case watching
    /// macOS turned Shotcard away.
    case refused
    /// The folder is not there, or cannot be watched.
    case missing
}

/// Watches one folder for entries that appear after the watch began.
/// Uses a kqueue vnode source on the folder, so it costs nothing while idle.
///
/// All mutable state lives on `queue`; the class is Sendable because nothing touches that
/// state from anywhere else.
final class FolderWatcher: @unchecked Sendable {
    let folder: URL
    private let queue = DispatchQueue(label: "info.gabrimatic.shotcard.watcher", qos: .userInitiated)
    private var source: DispatchSourceFileSystemObject?
    private var known: Set<String> = []
    private var scanPending = false
    private let onNewEntry: @Sendable (URL) -> Void
    private let onStatus: @Sendable (FolderStatus) -> Void
    private let log = AppFacts.log("watcher")
    /// The try that is running, or nil. The first read of a protected folder blocks until the user
    /// answers macOS's prompt, so a separate timer reports the wait.
    private let running = Mutex<Int?>(nil)
    private let tries = Mutex(0)
    /// How long a folder that is missing is left before it is looked for again.
    private static let retryDelay: TimeInterval = 5

    init(folder: URL, onNewEntry: @escaping @Sendable (URL) -> Void, onStatus: @escaping @Sendable (FolderStatus) -> Void) {
        self.folder = folder
        self.onNewEntry = onNewEntry
        self.onStatus = onStatus
    }

    /// Lists the folder and starts watching it. Safe to call again at any time: a watch that already
    /// runs stays as it is, and one that was refused tries once more.
    func start() {
        let id = tries.withLock { $0 += 1; return $0 }
        queue.async {
            self.running.withLock { $0 = id }
            self.begin()
            self.running.withLock { $0 = nil }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.running.withLock({ $0 }) != nil else { return }
            self.log.info("waiting for access to \(self.folder.lastPathComponent, privacy: .public)")
            self.onStatus(.waiting)
        }
    }

    private func begin() {
        guard source == nil else { return onStatus(.watching) }
        // The first read of ~/Downloads is where macOS asks for access to it.
        do {
            known = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        } catch {
            return fail(Self.reason(for: error), error.localizedDescription)
        }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else {
            let code = errno
            return fail(code == EPERM || code == EACCES ? .refused : .missing, String(cString: strerror(code)))
        }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: queue)
        src.setEventHandler { [weak self] in
            guard let self, let src = self.source else { return }
            // The folder itself was renamed or deleted: start over on the path.
            if !src.data.intersection([.rename, .delete]).isEmpty {
                self.fail(.missing, "moved or deleted")
                return
            }
            self.scheduleScan()
        }
        src.setCancelHandler { close(fd) }
        source = src
        src.resume()
        log.info("watching \(self.folder.lastPathComponent, privacy: .public), \(self.known.count) existing entries")
        onStatus(.watching)
        // Anything saved between the listing and the watch is new too.
        scan()
    }

    private static func reason(for error: Error) -> FolderStatus {
        (error as? CocoaError)?.code == .fileReadNoPermission ? .refused : .missing
    }

    /// Ends the watch and says why. A refusal waits for the user, who has to change something first. A
    /// missing folder can come back by itself, so it is looked for again.
    private func fail(_ status: FolderStatus, _ detail: String) {
        source?.cancel()
        source = nil
        log.error("\(self.folder.lastPathComponent, privacy: .public) is \(String(describing: status), privacy: .public): \(detail, privacy: .public)")
        onStatus(status)
        guard status == .missing else { return }
        queue.asyncAfter(deadline: .now() + Self.retryDelay) { [weak self] in self?.begin() }
    }

    private func scheduleScan() {
        guard !scanPending else { return }
        scanPending = true
        queue.asyncAfter(deadline: .now() + .milliseconds(30)) { [weak self] in
            guard let self else { return }
            self.scanPending = false
            self.scan()
        }
    }

    private func scan() {
        guard source != nil else { return }
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            // Access was taken away while Shotcard was running, or the folder is gone.
            return fail(Self.reason(for: error), error.localizedDescription)
        }
        let current = Set(names)
        let added = current.subtracting(known)
        // Keep only what exists now, so a name that is deleted and created
        // again is treated as new.
        known = current
        for name in added.sorted() {
            onNewEntry(folder.appendingPathComponent(name))
        }
    }
}
