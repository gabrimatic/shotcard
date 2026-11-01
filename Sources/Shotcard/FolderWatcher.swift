import Foundation
import Synchronization
import os

/// Watches one folder for entries that appear after the watcher started.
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
    private var stopped = false
    private let retryDelay: TimeInterval
    private let onNewEntry: @Sendable (URL) -> Void
    private let onStatus: @Sendable (String?) -> Void
    private let log = Logger(subsystem: "info.gabrimatic.shotcard", category: "watcher")
    /// Set once the first listing returns. The first read of a protected folder blocks until the
    /// user answers macOS's access prompt, so a separate timer reports the wait.
    private let listed = Mutex(false)

    /// `onStatus` gets a short problem description, or nil once the folder is readable.
    init(folder: URL, retryDelay: TimeInterval = 5,
         onNewEntry: @escaping @Sendable (URL) -> Void, onStatus: @escaping @Sendable (String?) -> Void) {
        self.folder = folder
        self.retryDelay = retryDelay
        self.onNewEntry = onNewEntry
        self.onStatus = onStatus
    }

    func start() {
        queue.async { self.startOnQueue() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.listed.withLock({ $0 }) else { return }
            self.log.info("still waiting for access to \(self.folder.lastPathComponent, privacy: .public)")
            self.onStatus("Waiting for access to \(self.folder.lastPathComponent)")
        }
    }

    func stop() {
        queue.sync {
            stopped = true
            source?.cancel()
            source = nil
        }
    }

    private func startOnQueue() {
        guard source == nil, !stopped else { return }
        // The first read of ~/Downloads is where macOS asks for folder access.
        do {
            known = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
            listed.withLock { $0 = true }
        } catch {
            listed.withLock { $0 = true }
            log.error("cannot list \(self.folder.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            onStatus("No access to \(folder.lastPathComponent)")
            retryLater()
            return
        }
        let fd = open(folder.path, O_EVTONLY)
        if fd < 0 {
            let reason = String(cString: strerror(errno))
            log.error("cannot watch \(self.folder.lastPathComponent, privacy: .public): \(reason, privacy: .public)")
            onStatus("Cannot watch \(folder.lastPathComponent)")
            retryLater()
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: queue)
        src.setEventHandler { [weak self] in
            guard let self, let src = self.source else { return }
            // The folder itself was renamed or deleted: start over on the path.
            if !src.data.intersection([.rename, .delete]).isEmpty {
                self.log.error("watched folder moved or deleted, restarting")
                src.cancel()
                self.source = nil
                self.onStatus("\(self.folder.lastPathComponent) moved or was deleted")
                self.retryLater()
                return
            }
            self.scheduleScan()
        }
        src.setCancelHandler { close(fd) }
        source = src
        src.resume()
        log.info("watching \(self.folder.lastPathComponent, privacy: .public), \(self.known.count) existing entries")
        onStatus(nil)
    }

    private func retryLater() {
        queue.asyncAfter(deadline: .now() + retryDelay) { [weak self] in self?.startOnQueue() }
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
        guard !stopped, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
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
