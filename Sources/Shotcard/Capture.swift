import AVFoundation
import AppKit
import ImageIO
import os

/// One capture as the card shows it. Pixel data stays a small thumbnail; the full image is
/// read from disk only when it is copied, pinned or edited.
struct Capture: Identifiable, Sendable {
    let id = UUID()
    /// Moves once, when Apple Intelligence names the file.
    var url: URL
    let kind: CaptureKind
    /// A preview of at most 900 px on the long side.
    let thumbnail: CGImage?
    /// Pixel size of the original image or video frame.
    let pixelSize: CGSize
    /// Seconds, for recordings.
    let duration: Double?

    var name: String { url.lastPathComponent }

    var accessibilityName: String {
        switch kind {
        case .image: return "Screenshot"
        case .video: return "Screen recording"
        }
    }

    /// 0:07, 1:05, 1:02:03.
    static func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

enum CaptureLoader {
    private static let log = Logger(subsystem: "info.gabrimatic.shotcard", category: "loader")
    static let thumbnailMax = 900
    /// More pixels than any display has (an 8K panel has 33 million).
    static let maxPixels: Double = 100_000_000

    /// Waits until the file stops growing. Screen recordings are written over several seconds.
    static func waitUntilStable(_ url: URL, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var lastSize: Int64 = -1
        while Date() < deadline {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            if size > 0 && size == lastSize { return true }
            lastSize = size
            try? await Task.sleep(for: .milliseconds(60))
        }
        return false
    }

    /// Reads an image capture: the bytes (for the first copy to the clipboard, then dropped)
    /// and a small thumbnail.
    static func loadImage(_ url: URL) -> (Capture, Data)? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let w = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let h = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        // The header is read before any pixel: a file this large is not a capture, and decoding it
        // would take gigabytes.
        guard w * h <= maxPixels else { return nil }
        guard let thumb = thumbnail(source) else { return nil }
        let size = w > 0 && h > 0 ? CGSize(width: w, height: h) : CGSize(width: thumb.width, height: thumb.height)
        return (Capture(url: url, kind: .image, thumbnail: thumb, pixelSize: size, duration: nil), data)
    }

    static func thumbnail(_ source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailMax,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Reads a recording's poster frame and duration. A recording that cannot be decoded
    /// still gets a card, with the file icon in place of the frame.
    static func loadVideo(_ url: URL, logFailures: Bool = true) async -> Capture {
        let asset = AVURLAsset(url: url)
        var duration: Double?
        var size = CGSize.zero
        var poster: CGImage?
        do {
            let d = try await asset.load(.duration)
            if d.isNumeric { duration = d.seconds }
            if let track = try await asset.loadTracks(withMediaType: .video).first {
                let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
                let r = CGRect(origin: .zero, size: natural).applying(transform)
                size = CGSize(width: abs(r.width), height: abs(r.height))
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: thumbnailMax, height: thumbnailMax)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 2)
            // A frame a little in, so a recording that starts on a fade is not black.
            let at = CMTime(seconds: min(0.3, (duration ?? 0) / 2), preferredTimescale: 600)
            poster = try await generator.image(at: at).image
        } catch {
            if logFailures {
                log.error("poster frame failed for \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return Capture(url: url, kind: .video, thumbnail: poster, pixelSize: size, duration: duration)
    }

    /// Reads a recording once it can be opened. A movie gets its header when the recording
    /// ends, so a file that has stopped growing for a moment may still be unfinished and
    /// AVFoundation says "Cannot Open". Tries again every `retry` while the file still changes,
    /// and stops when it has not changed for `quiet` seconds (the file is damaged) or after
    /// `timeout` seconds. A recording that never opens still gets its card, with a file icon.
    static func loadVideoWhenReadable(_ url: URL, timeout: TimeInterval = 30, quiet: TimeInterval = 4,
                                      retry: Duration = .milliseconds(500)) async -> Capture {
        func size() -> Int64? {
            (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        }
        let deadline = Date().addingTimeInterval(timeout)
        var capture = await loadVideo(url, logFailures: false)
        var lastSize = size()
        var changedAt = Date()
        while capture.duration == nil, Date() < deadline {
            try? await Task.sleep(for: retry)
            guard let now = size() else { break }
            if now != lastSize {
                lastSize = now
                changedAt = Date()
            } else if Date().timeIntervalSince(changedAt) >= quiet {
                break
            }
            capture = await loadVideo(url, logFailures: false)
        }
        if capture.duration == nil {
            log.error("recording never became readable: \(url.lastPathComponent, privacy: .public)")
        } else if capture.thumbnail == nil {
            log.error("no poster frame for \(url.lastPathComponent, privacy: .public)")
        }
        return capture
    }

    /// The full image for pinning or editing, downsampled to at most `maxPixel` on the long side.
    static func fullImage(_ url: URL, maxPixel: Int? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        if let maxPixel {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Point size for display: the image's DPI tells Retina captures (144) from 1x ones.
    static func pointSize(_ url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue else { return nil }
        let dpi = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        let scale = max(1, dpi / 72)
        return CGSize(width: w / scale, height: h / scale)
    }
}
