import AppKit
import os

/// What the bundle says about this app. Every surface reads its name and version here, so no two disagree.
enum AppFacts {
    static let bundleID = Bundle.main.bundleIdentifier ?? "info.gabrimatic.app"

    static let name: String = {
        let info = Bundle.main.infoDictionary
        return info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String ?? ProcessInfo.processInfo.processName
    }()

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    static var versionLine: String { "Version \(version) (\(build))" }

    static let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "© 2026 Soroush Yousefpour"

    /// The repository's name is the app's, in lower case.
    static var slug: String { name.lowercased() }
    static var websiteURL: URL? { URL(string: "https://gabrimatic.github.io/\(slug)/") }
    static var sourceURL: URL? { URL(string: "https://github.com/gabrimatic/\(slug)") }
    static var issuesURL: URL? { URL(string: "https://github.com/gabrimatic/\(slug)/issues") }

    static func log(_ category: String) -> Logger { Logger(subsystem: bundleID, category: category) }
}
