import AppKit
import ImageIO

@MainActor
enum Clipboard {
    /// Keeps the lazy TIFF provider alive until the next copy replaces it.
    private static var provider: TIFFProvider?
    /// What Shotcard last put on each pasteboard, so a later trash can clean up after itself.
    private static var lastWrite: [String: (url: URL, change: Int, png: Data?)] = [:]

    /// Puts a capture on a pasteboard. Images go on as PNG data plus the file URL, with TIFF
    /// rendered only if an app asks for it. Videos go on as the file URL. Image editors,
    /// chat apps and Finder all paste the right thing.
    @discardableResult
    static func copy(_ url: URL, kind: CaptureKind, imageData: Data? = nil, to pasteboard: NSPasteboard = .general) -> Bool {
        let item = NSPasteboardItem()
        provider = nil
        var png: Data?
        if kind == .image {
            guard let data = imageData ?? (try? Data(contentsOf: url)) else { return false }
            switch url.pathExtension.lowercased() {
            case "png":
                png = data
                item.setData(data, forType: .png)
            case "pdf":
                item.setData(data, forType: .pdf)
            default:
                guard let converted = pngData(from: data) else { return false }
                png = converted
                item.setData(converted, forType: .png)
            }
            let tiff = TIFFProvider(data: data)
            item.setDataProvider(tiff, forTypes: [.tiff])
            provider = tiff
        }
        item.setString(url.absoluteString, forType: .fileURL)
        pasteboard.clearContents()
        let ok = pasteboard.writeObjects([item])
        if ok { lastWrite[pasteboard.name.rawValue] = (url, pasteboard.changeCount, png) }
        return ok
    }

    /// The file behind the last copy was renamed: keeps what is on the pasteboard pointing at it,
    /// unless something else was copied since.
    static func fileMoved(from old: URL, to new: URL, on pasteboard: NSPasteboard) {
        guard let last = lastWrite[pasteboard.name.rawValue], last.url == old, last.change == pasteboard.changeCount else { return }
        copy(new, kind: .image, imageData: last.png, to: pasteboard)
    }

    /// Copies an edited image that has no file of its own yet. `pointSize` is the picture's size in
    /// points: it goes into the PNG as its resolution, so a Retina capture pastes at its own size and
    /// not twice as large.
    @discardableResult
    static func copy(image: CGImage, pointSize: CGSize? = nil, to pasteboard: NSPasteboard = .general) -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        if let pointSize, pointSize.width > 0, pointSize.height > 0 { rep.size = pointSize }
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        provider = nil
        return pasteboard.writeObjects([item])
    }

    @discardableResult
    static func copy(text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    /// After a capture moves to the Trash: if the clipboard still holds exactly what Shotcard
    /// put there, keep the picture and drop the file URL, which now points into the Trash.
    static func forget(_ url: URL, on pasteboard: NSPasteboard = .general) {
        guard let last = lastWrite[pasteboard.name.rawValue], last.url == url,
              last.change == pasteboard.changeCount else { return }
        lastWrite[pasteboard.name.rawValue] = nil
        pasteboard.clearContents()
        if let png = last.png {
            let item = NSPasteboardItem()
            item.setData(png, forType: .png)
            pasteboard.writeObjects([item])
        }
        provider = nil
    }

    /// The PNG form of a capture saved in another format, at the same resolution (a Retina JPEG stays 144 dpi).
    static func pngData(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        if let dpi = (props?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue, dpi > 72 {
            rep.size = NSSize(width: Double(image.width) * 72 / dpi, height: Double(image.height) * 72 / dpi)
        }
        return rep.representation(using: .png, properties: [:])
    }

    /// The first page of a PDF capture as a bitmap at Retina scale, for apps that paste pictures only.
    nonisolated static func tiffData(fromPDF data: Data) -> Data? {
        guard let page = NSPDFImageRep(data: data), page.size.width > 0, page.size.height > 0 else { return nil }
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(page.size.width * scale), pixelsHigh: Int(page.size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = page.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        page.draw(in: NSRect(origin: .zero, size: page.size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.tiffRepresentation
    }
}

/// Renders TIFF only when a pasting app asks for it.
private final class TIFFProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private let data: Data

    init(data: Data) { self.data = data }

    nonisolated func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        autoreleasepool {
            guard type == .tiff else { return }
            // A PDF capture has no bitmap of its own: its first page is drawn for the paste.
            if let tiff = NSBitmapImageRep(data: data)?.tiffRepresentation ?? Clipboard.tiffData(fromPDF: data) {
                item.setData(tiff, forType: .tiff)
            }
        }
    }
}
