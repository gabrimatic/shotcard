import Foundation
import Synchronization
import CryptoKit

enum CaptureKind: Sendable {
    case image
    case video
}

/// Decides whether a file in the watched folder is a fresh macOS capture.
///
/// A file counts when it is not hidden, has no quarantine flag (so a screenshot
/// downloaded from the web is left alone), has an image or video extension, was not
/// written by Shotcard itself, and either carries the system's screen-capture marker or
/// uses the system's screenshot / screen recording file name.
enum CaptureMatcher {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tif", "tiff", "gif", "bmp", "pdf"]
    static let videoExtensions: Set<String> = ["mov", "mp4"]

    // macOS writes "Screenshot 2026-10-29 at 7.19.42\u{202F}AM.png" (narrow
    // no-break space before AM/PM) and "Screen Recording 2026-... .mov".
    // Older systems used "Screen Shot". A copy suffix like " (2)" is allowed.
    static let namePattern: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^(Screenshot|Screen Shot|Screen Recording) \d{4}-\d{2}-\d{2} at [0-9][0-9.:]*(\p{Zs}?[AP]M)?( \(\d+\))?\.[A-Za-z0-9]+$"#,
        options: [.caseInsensitive]
    )

    // In other languages macOS keeps the shape and changes the words: "Bildschirmfoto 2026-10-29 um
    // 19.19.42.png", "Capture d’écran 2026-10-29 à 19.19.42.png", "スクリーンショット 2026-10-29 19.19.42.png".
    static let localizedNamePattern: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^\S.{0,60} \d{4}-\d{2}-\d{2} (\S{1,12} ){0,2}\d{1,2}[.:]\d{2}[.:]\d{2}(\p{Zs}?\S{1,6})?( \(\d+\))?\.[A-Za-z0-9]+$"#
    )
    static let datePattern: NSRegularExpression? = try? NSRegularExpression(pattern: #"\d{4}-\d{2}-\d{2} "#)

    static func extensionKind(_ url: URL) -> CaptureKind? {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) { return .image }
        if videoExtensions.contains(ext) { return .video }
        return nil
    }

    static func hasCaptureName(_ name: String) -> Bool {
        guard let namePattern else { return false }
        return namePattern.firstMatch(in: name, options: [], range: NSRange(name.startIndex..., in: name)) != nil
    }

    /// True when macOS itself named this capture: the English name, or the same shape in another
    /// language on a file that carries the system's marker. Detection does not use this (the marker
    /// alone is enough there); it tells a capture under its own name from a copy or a renamed one.
    static func isSystemNamed(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if hasCaptureName(name) { return true }
        guard let localizedNamePattern, hasXattr(url, "com.apple.metadata:kMDItemIsScreenCapture") else { return false }
        return localizedNamePattern.firstMatch(in: name, options: [], range: NSRange(name.startIndex..., in: name)) != nil
    }

    /// Where the date starts in a system name; everything from there on is kept when the file is renamed.
    static func dateStart(in name: String) -> String.Index? {
        guard let match = datePattern?.firstMatch(in: name, options: [], range: NSRange(name.startIndex..., in: name)) else { return nil }
        return Range(match.range, in: name)?.lowerBound
    }

    static func kind(of url: URL, now: Date = Date()) -> CaptureKind? {
        let name = url.lastPathComponent
        if name.hasPrefix(".") { return nil }
        guard let kind = extensionKind(url) else { return nil }
        // macOS saves a capture as a plain file. A link, a folder or anything else under a capture's
        // name is not one, and a link would hand over whatever it points at.
        guard isRegularFile(url) else { return nil }
        if OwnWrites.shared.contains(url) { return nil }
        if hasXattr(url, "com.apple.quarantine") { return nil }
        // Both routes need a fresh file, so an old screenshot copied or moved into the folder
        // (Finder keeps its dates) is left alone. Captures under a custom or localized name
        // still carry the system marker.
        guard hasCaptureName(name) || hasXattr(url, "com.apple.metadata:kMDItemIsScreenCapture") else { return nil }
        return isFresh(url, now: now, kind: kind) ? kind : nil
    }

    /// The newest capture in a folder, by the same rules minus freshness. `known` is one that was handled
    /// already and counts whatever its name is now.
    static func latest(in folder: URL, kind wanted: CaptureKind? = nil, or known: URL? = nil) -> URL? {
        let keys: [URLResourceKey] = [.creationDateKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                         options: [.skipsHiddenFiles]) else { return nil }
        let captures = entries.filter { url in
            if let known, url.lastPathComponent == known.lastPathComponent { return true }
            guard let k = extensionKind(url), wanted == nil || k == wanted, isRegularFile(url) else { return false }
            if hasXattr(url, "com.apple.quarantine") { return false }
            return hasCaptureName(url.lastPathComponent) || hasXattr(url, "com.apple.metadata:kMDItemIsScreenCapture")
        }
        return captures.max { a, b in
            let da = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return da < db
        }
    }

    /// A recording is created when it starts and finished when it stops, so for videos the
    /// modification date counts too; an image is judged by its creation date.
    static func isFresh(_ url: URL, now: Date, kind: CaptureKind = .image) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]) else { return false }
        var stamps = [values.creationDate]
        if kind == .video { stamps.append(values.contentModificationDate) }
        return stamps.contains { $0.map { abs($0.timeIntervalSince(now)) < 60 } ?? false }
    }

    /// True for a plain file. The link itself is looked at, never what it points to.
    static func isRegularFile(_ url: URL) -> Bool {
        var st = stat()
        let ok = url.withUnsafeFileSystemRepresentation { $0.map { lstat($0, &st) == 0 } ?? false }
        return ok && (st.st_mode & S_IFMT) == S_IFREG
    }

    static func hasXattr(_ url: URL, _ name: String) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW) >= 0
        }
    }
}

/// Paths Shotcard itself is about to write into a watched folder (a drop, an edited save),
/// so the watcher never mistakes them for a new capture. Entries expire after a minute.
final class OwnWrites: Sendable {
    static let shared = OwnWrites()
    private let entries = Mutex<[String: Date]>([:])

    func insert(_ url: URL, now: Date = Date()) {
        entries.withLock { map in
            map = map.filter { now.timeIntervalSince($0.value) < 60 }
            map[url.standardizedFileURL.path] = now
        }
    }

    func contains(_ url: URL, now: Date = Date()) -> Bool {
        entries.withLock { map in
            guard let stamp = map[url.standardizedFileURL.path] else { return false }
            return now.timeIntervalSince(stamp) < 60
        }
    }
}

/// Remembers the captures already handled, by file identity and by content, so a Finder
/// rename or Duplicate of a capture (which keeps the screen-capture marker) is not taken for a
/// second capture.
///
/// For a minute, the same file and a copy with the same creation date count as one capture.
/// For an hour, a copy with the same content under a name that is not the system's counts as
/// one too: Duplicate and `cp` give the copy a new creation date and keep the marker, so only
/// the content tells it from a new capture. A file under the system's own name is always judged
/// on its own, because a second screenshot of a screen that did not change has the same
/// pixels and is a real capture.
final class CaptureLedger: Sendable {
    static let shared = CaptureLedger()

    static let identityWindow: TimeInterval = 60
    static let contentWindow: TimeInterval = 3600
    private static let capacity = 64

    private struct Entry { let id: FileID; let digest: Data; let created: Date; let stamp: Date }
    private struct FileID: Hashable { let device: Int32; let inode: UInt64 }
    private let entries = Mutex<[Entry]>([])

    /// True when this file is a new capture; false when it is the same file or a copy of one
    /// handled recently. Records the file on true.
    func claim(_ url: URL, now: Date = Date()) -> Bool {
        var st = stat()
        let ok = url.withUnsafeFileSystemRepresentation { $0.map { stat($0, &st) == 0 } ?? false }
        // If the file cannot be identified, let it through: a missed capture is worse than a rare duplicate.
        guard ok else { return true }
        let id = FileID(device: st.st_dev, inode: UInt64(st.st_ino))
        let created = Date(timeIntervalSince1970: TimeInterval(st.st_birthtimespec.tv_sec) + TimeInterval(st.st_birthtimespec.tv_nsec) / 1e9)
        let digest = Self.digest(url, size: Int(st.st_size))
        let systemNamed = CaptureMatcher.isSystemNamed(url)
        return entries.withLock { list in
            list.removeAll { now.timeIntervalSince($0.stamp) > Self.contentWindow }
            let recent = list.filter { now.timeIntervalSince($0.stamp) <= Self.identityWindow }
            if recent.contains(where: { $0.id == id }) { return false }
            if let digest {
                if recent.contains(where: { $0.digest == digest && abs($0.created.timeIntervalSince(created)) < 1 }) { return false }
                if !systemNamed, list.contains(where: { $0.digest == digest && $0.id != id }) { return false }
            }
            list.append(Entry(id: id, digest: digest ?? Data(), created: created, stamp: now))
            if list.count > Self.capacity { list.removeFirst(list.count - Self.capacity) }
            return true
        }
    }

    /// SHA-256 of the size and the first and last mebibyte: cheap for a long recording, exact for an image.
    private static func digest(_ url: URL, size: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let chunk = 1 << 20
        var hasher = SHA256()
        withUnsafeBytes(of: Int64(size)) { hasher.update(bufferPointer: $0) }
        guard let head = try? handle.read(upToCount: chunk) else { return nil }
        hasher.update(data: head)
        if size > 2 * chunk, (try? handle.seek(toOffset: UInt64(size - chunk))) != nil, let tail = try? handle.read(upToCount: chunk) {
            hasher.update(data: tail)
        }
        return Data(hasher.finalize())
    }
}
