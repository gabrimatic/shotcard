import AppKit
import ImageIO

/// Draws an image and its marks. The same code renders the editor's canvas and the saved file,
/// so what you see is exactly what is written.
struct MarkupRenderer: Sendable {
    let image: CGImage
    /// How bright the picture is in each cell of a coarse grid, 0 to 1.
    private let shades: [Double]
    private let columns: Int
    private let rows: Int

    /// Reads the whole picture once, so make it off the main thread.
    init(image: CGImage) {
        self.image = image
        let columns = 48, rows = max(1, min(96, Int((48 * Double(image.height) / Double(max(image.width, 1))).rounded())))
        self.columns = columns
        self.rows = rows
        var bytes = [UInt8](repeating: 255, count: columns * rows)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.interpolationQuality = .medium
            context?.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        }
        shades = bytes.map { Double($0) / 255 }
    }

    var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }
    private var longSide: CGFloat { CGFloat(max(image.width, image.height)) }
    func lineWidth(_ size: MarkupSize) -> CGFloat { max(4, longSide / 220) * size.factor }
    func fontSize(_ size: MarkupSize) -> CGFloat { max(24, longSide / 36) * size.factor }

    private func isDark(_ rect: CGRect) -> Bool {
        let sx = CGFloat(columns) / max(pixelSize.width, 1), sy = CGFloat(rows) / max(pixelSize.height, 1)
        func cell(_ value: CGFloat, _ count: Int) -> Int { min(max(Int(value), 0), count - 1) }
        var total = 0.0, count = 0.0
        for row in cell(rect.minY * sy, rows)...cell(rect.maxY * sy, rows) {
            for column in cell(rect.minX * sx, columns)...cell(rect.maxX * sx, columns) {
                total += shades[row * columns + column]
                count += 1
            }
        }
        return total / count < 0.4
    }

    /// Draws the picture into a flipped context, its top left at the origin of `rect`.
    static func drawImage(_ image: CGImage, in rect: CGRect, context: CGContext, quality: CGInterpolationQuality = .high) {
        context.saveGState()
        // The context is flipped; CGImage draws bottom-up, so flip it back for the image.
        context.translateBy(x: 0, y: rect.maxY + rect.minY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = quality
        context.draw(image, in: rect)
        context.restoreGState()
    }

    /// Draws one mark into a context whose user space is image pixels, origin top left (flipped).
    func draw(_ mark: Annotation, in context: CGContext) {
        let color = mark.color.nsColor.cgColor
        let width = lineWidth(mark.size)
        context.saveGState()
        defer { context.restoreGState() }
        switch mark.shape {
        case .arrow(let a, let b):
            context.setShadow(offset: .zero, blur: width * 1.2, color: Look.inkNS.withAlphaComponent(0.35).cgColor)
            context.addPath(Self.arrowPath(from: a, to: b, width: width))
            context.setFillColor(color)
            context.fillPath()
        case .box(let r):
            context.setShadow(offset: .zero, blur: width, color: Look.inkNS.withAlphaComponent(0.3).cgColor)
            let radius = min(width * 2.5, min(r.width, r.height) / 2)
            context.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.setStrokeColor(color)
            context.setLineWidth(width)
            context.strokePath()
        case .highlight(let r):
            // A marker darkens a light page. On a dark one that would be invisible, so there it adds light.
            let dark = isDark(r)
            context.setBlendMode(dark ? .screen : .multiply)
            context.setFillColor(color.copy(alpha: dark ? 0.6 : 0.4) ?? color)
            let radius = min(max(4, longSide / 220), min(r.width, r.height) / 4)
            context.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        case .redact(let r):
            // An opaque fill: nothing of the pixels underneath is kept, so nothing can be recovered
            // from the saved file. (Pixelation and blur leave a pattern that can be partly reversed.)
            context.setFillColor(Look.inkNS.cgColor)
            context.fill(r)
        case .text(let p, let string):
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            attributed(string, mark).draw(at: p)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func attributed(_ string: String, _ mark: Annotation) -> NSAttributedString {
        NSAttributedString(string: string, attributes: Self.textAttributes(size: fontSize(mark.size), color: mark.color))
    }

    /// The one text style: IBM Plex Sans semibold with a contrasting glow. The editor's live field
    /// uses these same attributes, so text looks the same while typing and once it is drawn.
    static func textAttributes(size: CGFloat, color: MarkupColor) -> [NSAttributedString.Key: Any] {
        // The glow is the other end of the palette: ice round ink and accent text, ink round ice text.
        let shadow = NSShadow()
        shadow.shadowColor = (color == .ice ? Look.inkNS : Look.iceNS).withAlphaComponent(0.9)
        shadow.shadowBlurRadius = size * 0.12
        shadow.shadowOffset = .zero
        // Asking for a weight the shared type has also registers the font file, which holds this one too.
        let medium = Look.nsFont(size, .medium)
        return [.font: NSFont(name: "IBMPlexSans-SemiBold", size: size) ?? medium, .foregroundColor: color.nsColor, .shadow: shadow]
    }

    /// A tapered arrow: a shaft that widens slightly toward a filled head.
    static func arrowPath(from a: CGPoint, to b: CGPoint, width: CGFloat) -> CGPath {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = max(hypot(dx, dy), 0.001)
        let ux = dx / length, uy = dy / length
        let px = -uy, py = ux
        let head = min(length * 0.45, width * 5.5)
        let headHalf = head * 0.62
        let neck = CGPoint(x: b.x - ux * head, y: b.y - uy * head)
        let tail = width * 0.35, shaft = width * 0.75
        let path = CGMutablePath()
        path.move(to: CGPoint(x: a.x + px * tail, y: a.y + py * tail))
        path.addLine(to: CGPoint(x: neck.x + px * shaft, y: neck.y + py * shaft))
        path.addLine(to: CGPoint(x: neck.x + px * headHalf, y: neck.y + py * headHalf))
        path.addLine(to: b)
        path.addLine(to: CGPoint(x: neck.x - px * headHalf, y: neck.y - py * headHalf))
        path.addLine(to: CGPoint(x: neck.x - px * shaft, y: neck.y - py * shaft))
        path.addLine(to: CGPoint(x: a.x - px * tail, y: a.y - py * tail))
        path.closeSubpath()
        return path
    }

    // MARK: Where a mark is

    /// The rectangle a mark takes up, for its outline.
    func bounds(of mark: Annotation) -> CGRect {
        switch mark.shape {
        case .arrow(let a, let b): return Self.arrowPath(from: a, to: b, width: lineWidth(mark.size)).boundingBox
        case .box(let r), .highlight(let r), .redact(let r): return r
        case .text(let p, let string): return CGRect(origin: p, size: attributed(string, mark).size())
        }
    }

    /// Whether a point is on a mark, give or take `slack` pixels. A box is its line, so what it frames can
    /// still be marked.
    func hits(_ mark: Annotation, at p: CGPoint, slack: CGFloat) -> Bool {
        switch mark.shape {
        case .arrow(let a, let b):
            let path = Self.arrowPath(from: a, to: b, width: lineWidth(mark.size))
            return path.contains(p) || path.copy(strokingWithWidth: slack * 2, lineCap: .round, lineJoin: .round, miterLimit: 4).contains(p)
        case .box(let r):
            let reach = lineWidth(mark.size) / 2 + slack
            return r.insetBy(dx: -reach, dy: -reach).contains(p) && !r.insetBy(dx: reach, dy: reach).contains(p)
        case .highlight, .redact, .text:
            return bounds(of: mark).insetBy(dx: -slack / 2, dy: -slack / 2).contains(p)
        }
    }

    // MARK: The finished picture

    /// The kept part of the image with all marks, at full resolution.
    func render(_ content: MarkupDocument.Content) -> CGImage? {
        let region = content.crop ?? CGRect(origin: .zero, size: pixelSize)
        let own = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let space = own.model == .rgb ? own : (CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB())
        guard let context = CGContext(data: nil, width: Int(region.width), height: Int(region.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: -region.minX, y: region.maxY)
        context.scaleBy(x: 1, y: -1)
        Self.drawImage(image, in: CGRect(origin: .zero, size: pixelSize), context: context)
        content.marks.forEach { draw($0, in: context) }
        return context.makeImage()
    }
}

/// Writes an edited image over the original, keeping its format, DPI and extended attributes
/// (the system's screen-capture marker), so it still behaves like the capture it was.
enum ImageSaver {
    enum SaveError: LocalizedError {
        case undrawable, unreadable, unwritable(String)
        var errorDescription: String? {
            switch self {
            case .undrawable: return "There was not enough memory to draw it. Your markup is still here."
            case .unreadable: return "The original file was moved or deleted. Copy still puts your edited picture on the clipboard."
            case .unwritable(let reason): return "\(reason) Copy still puts your edited picture on the clipboard."
            }
        }
    }

    /// `hidesParts` is for a picture with something redacted or cropped away: the description written for
    /// Spotlight tells what the whole picture showed, so it does not come along.
    static func save(_ image: CGImage, over url: URL, hidesParts: Bool) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source) else {
            throw SaveError.unreadable
        }
        var props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        props[kCGImagePropertyOrientation] = 1
        props.removeValue(forKey: kCGImagePropertyPixelWidth)
        props.removeValue(forKey: kCGImagePropertyPixelHeight)
        // The size is written down here too, and a crop changes it.
        if var exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = image.width
            exif[kCGImagePropertyExifPixelYDimension] = image.height
            props[kCGImagePropertyExifDictionary] = exif
        }
        let folder = url.deletingLastPathComponent()
        let temp = folder.appendingPathComponent(".shotcard-\(UUID().uuidString)")
        OwnWrites.shared.insert(url)
        OwnWrites.shared.insert(temp)
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, type, 1, nil) else {
            throw SaveError.unwritable("The folder cannot be written to.")
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: temp)
            throw SaveError.unwritable("The file could not be written.")
        }
        copyXattrs(from: url, to: temp)
        do {
            // The system hands the old file's attributes to the new one, so the description goes after that.
            let saved = try FileManager.default.replaceItemAt(url, withItemAt: temp) ?? url
            if hidesParts { ShotFiler.forgetDescription(of: saved) }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw SaveError.unwritable(error.localizedDescription)
        }
    }

    /// Copies every extended attribute except the quarantine flag.
    private static func copyXattrs(from src: URL, to dst: URL) {
        src.withUnsafeFileSystemRepresentation { s in
            dst.withUnsafeFileSystemRepresentation { d in
                guard let s, let d else { return }
                let size = listxattr(s, nil, 0, XATTR_NOFOLLOW)
                guard size > 0 else { return }
                var names = [CChar](repeating: 0, count: size)
                guard listxattr(s, &names, size, XATTR_NOFOLLOW) == size else { return }
                let list = names.split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
                for name in list where name != "com.apple.quarantine" {
                    let len = getxattr(s, name, nil, 0, 0, XATTR_NOFOLLOW)
                    guard len >= 0 else { continue }
                    var value = [UInt8](repeating: 0, count: max(len, 1))
                    let read = getxattr(s, name, &value, len, 0, XATTR_NOFOLLOW)
                    guard read == len else { continue }
                    _ = setxattr(d, name, value, len, 0, XATTR_NOFOLLOW)
                }
            }
        }
    }
}
