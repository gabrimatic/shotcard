import AppKit
import Darwin

/// Starting, restarting and ending the app cleanly.
@MainActor
enum Launch {
    private static let restartArgument = "--restarted"
    private static var termination: DispatchSourceSignal?
    private static var leaving: Task<Void, Never>?

    // MARK: One copy

    /// One instance only: a second launch hands over to the running copy, which shows its window, and ends.
    /// A newer version takes over instead, and so does a copy started by `restart`, once the old one is gone.
    static func handOverIfRunning() {
        guard let running = otherCopy() else { return }
        let takesOver = CommandLine.arguments.contains(restartArgument) || isNewer(than: running)
        if takesOver {
            if !CommandLine.arguments.contains(restartArgument) { running.terminate() }
            for _ in 0..<60 {
                usleep(100_000)
                if otherCopy() == nil { return }
            }
        }
        guard let still = otherCopy() else { return }
        if let url = still.bundleURL { NSWorkspace.shared.open(url) }
        exit(0)
    }

    /// Another copy that was here first. Of two started together only the later one yields, so they never
    /// both leave or both stay.
    private static func otherCopy() -> NSRunningApplication? {
        let own = getpid(), ownStart = startTime(own)
        return NSRunningApplication.runningApplications(withBundleIdentifier: AppFacts.bundleID).first { other in
            let pid = other.processIdentifier
            guard pid != own, pid > 0, !other.isTerminated, kill(pid, 0) == 0 else { return false }
            let start = startTime(pid)
            return start == ownStart ? pid < own : start < ownStart
        }
    }

    private static func startTime(_ pid: pid_t) -> UInt64 {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return 0 }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    private static func isNewer(than running: NSRunningApplication) -> Bool {
        guard let url = running.bundleURL, url.standardizedFileURL != Bundle.main.bundleURL.standardizedFileURL,
              let theirs = build(at: url), let ours = Int(AppFacts.build) else { return false }
        return ours > theirs
    }

    /// The build number of an app on disk, read from its Info.plist, not from a cached bundle.
    static func build(at app: URL) -> Int? { (info(at: app)?["CFBundleVersion"] as? String).flatMap(Int.init) }

    static func info(at app: URL) -> [String: Any]? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
    }

    // MARK: Ending and restarting

    /// A plain `kill` skips `applicationWillTerminate`; this turns it into a normal quit.
    static func quitOnTerminate() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        termination = source
    }

    /// Launch leaves freed heap behind; this hands it back once everything has settled.
    static func returnMemorySoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    static func restart() { carryOn(from: Bundle.main.bundleURL) }

    /// Starts the app at `url` and ends this copy. The new one waits for this one to go before it does
    /// anything, so macOS reports it as started only after that: this copy must not wait for the report.
    static func carryOn(from url: URL, failed: (@MainActor (Error) -> Void)? = nil) {
        guard leaving == nil else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = [restartArgument]
        let task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { NSApp.terminate(nil) }
        }
        leaving = task
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            guard let error else { return }
            task.cancel()
            Task { @MainActor in
                leaving = nil
                failed?(error)
            }
        }
    }

    /// Running a Shortcuts action makes the system open the app in the background, and that arrives as a
    /// reopen too. Nobody opened the app then, so no window shows for it. True while the Apple event
    /// being handled came from `linkd`, the system service that runs App Intents.
    static var reopenedByIntentService: Bool {
        let senderPID: AEKeyword = 0x7370_6964 // 'spid', keySenderPIDAttr
        guard let pid = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: senderPID)?.int32Value, pid > 0 else { return false }
        var name = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &name, UInt32(name.count)) > 0 else { return false }
        return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) == "linkd"
    }
}
