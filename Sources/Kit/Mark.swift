import AppKit

/// One layer of an app's mark, on a 24-unit grid with y down. An app's mark lives in its BrandMark.swift:
/// ice layers, and exactly one in accent, the part that matters. The app icon, the menu bar image and the
/// website all draw from it, so they can never differ.
struct MarkLayer: @unchecked Sendable {
    /// Quiet is for what the subject sits in, so the subject stands out from it.
    enum Tone { case ice, quiet, accent }
    let name: String
    /// Never changed once built.
    let path: CGPath
    var tone = Tone.ice
}

enum Mark {
    static let grid: CGFloat = 24
    static let ice = CGColor(srgbRed: 0xBB / 255.0, green: 0xE1 / 255.0, blue: 0xFA / 255.0, alpha: 1)
    /// The accent with a fifth of ice in it, which holds against ink at small sizes.
    static let accent = CGColor(srgbRed: 0x4D / 255.0, green: 0x95 / 255.0, blue: 0xC5 / 255.0, alpha: 1)
    /// Ice at 0.55 on the tile's ink.
    static let quiet = CGColor(srgbRed: 0x73 / 255.0, green: 0x8D / 255.0, blue: 0x9D / 255.0, alpha: 1)

    /// Paints layers, listed front first, on a context whose unit is one grid unit, y down.
    static func draw(_ layers: [MarkLayer], in context: CGContext, ice: CGColor = ice, quiet: CGColor = quiet, accent: CGColor = accent) {
        for layer in layers.reversed() {
            context.setFillColor(layer.tone == .accent ? accent : layer.tone == .quiet ? quiet : ice)
            context.addPath(layer.path)
            context.fillPath()
        }
    }

    /// The menu bar image, a template so macOS tints it. The accent part is drawn lighter there, since one
    /// colour cannot tell it apart.
    static func menuBarImage(_ layers: [MarkLayer], description: String, side: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.translateBy(x: 0, y: side)
            context.scaleBy(x: side / grid, y: -side / grid)
            draw(layers, in: context, ice: CGColor(gray: 0, alpha: 1), quiet: CGColor(gray: 0, alpha: 0.7), accent: CGColor(gray: 0, alpha: 0.55))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    // MARK: Shapes

    static func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
        let r = min(radius, width / 2, height / 2)
        return CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: r, cornerHeight: r, transform: nil)
    }

    static func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius), transform: nil)
    }

    static func joined(_ paths: [CGPath]) -> CGPath {
        let path = CGMutablePath()
        paths.forEach { path.addPath($0) }
        return path
    }
}

extension CGPath {
    /// This shape with others cut out of it.
    func cutting(_ holes: CGPath...) -> CGPath { subtracting(Mark.joined(holes), using: .winding) }
}
