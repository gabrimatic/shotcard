import AppKit

/// Shotcard's mark: the corners of a screenshot selection around the captured card.
/// One drawing on a 24-unit grid, y down: solid ice, one accent part, detail cut out of it.
/// `scripts/make-icon.swift` paints it on the app icon's tile and `menuBarImage` draws it as a
/// template, so the two can never differ.
enum BrandMark {
    static let grid: CGFloat = 24

    /// The ice parts, each filled even-odd so its detail is cut out.
    static func icePaths() -> [CGPath] {
        let near: CGFloat = 2.2, far: CGFloat = 21.8, arm: CGFloat = 5.4
        let corners = CGMutablePath()
        for (x, y, dx, dy) in [(near, near, 1, 1), (far, near, -1, 1), (near, far, 1, -1), (far, far, -1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            corners.move(to: CGPoint(x: x + dx * arm, y: y))
            corners.addLine(to: CGPoint(x: x, y: y))
            corners.addLine(to: CGPoint(x: x, y: y + dy * arm))
        }
        return [corners.copy(strokingWithWidth: 3, lineCap: .round, lineJoin: .round, miterLimit: 4).normalized()]
    }

    /// The one accent part: the card.
    static func accentPaths() -> [CGPath] {
        [CGPath(roundedRect: CGRect(x: 7.4, y: 8, width: 9.2, height: 8), cornerWidth: 1.8, cornerHeight: 1.8, transform: nil)]
    }

    /// Paints the mark on a context whose unit is one grid unit, y down. Without an accent colour the
    /// accent part stays cut out.
    static func draw(in context: CGContext, ice: CGColor, accent: CGColor?) {
        context.setFillColor(ice)
        for path in icePaths() {
            context.addPath(path)
            context.fillPath(using: .evenOdd)
        }
        guard let accent else { return }
        context.setFillColor(accent)
        for path in accentPaths() {
            context.addPath(path)
            context.fillPath()
        }
    }

    /// The menu bar image: the same drawing in one colour, as a template so macOS tints it.
    static func menuBarImage(description: String) -> NSImage {
        let side: CGFloat = 18
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.translateBy(x: 0, y: side)
            context.scaleBy(x: side / grid, y: -side / grid)
            draw(in: context, ice: NSColor.black.cgColor, accent: NSColor.black.cgColor)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }
}
