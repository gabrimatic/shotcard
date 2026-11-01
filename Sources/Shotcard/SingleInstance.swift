import AppKit

/// One Shotcard at a time. A second launch (the binary run directly, or a double click while the
/// first is still starting) hands over to the running one, which shows its Settings, and exits.
enum SingleInstance {
    struct Candidate: Equatable {
        var pid: pid_t
        var isTerminated: Bool
        var bundleURL: URL?
    }

    /// The running copy to hand over to: not this process, not one that is already quitting.
    static func other(among running: [Candidate], myPID: pid_t) -> URL? {
        running.first { $0.pid != myPID && !$0.isTerminated && $0.bundleURL != nil }?.bundleURL
    }

    /// Call before the app starts. Returns only when no other copy is running.
    static func handOverIfRunning() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .map { Candidate(pid: $0.processIdentifier, isTerminated: $0.isTerminated, bundleURL: $0.bundleURL) }
        guard let url = other(among: running, myPID: getpid()) else { return }
        let done = DispatchSemaphore(value: 0)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in done.signal() }
        _ = done.wait(timeout: .now() + 3)
        exit(0)
    }
}
