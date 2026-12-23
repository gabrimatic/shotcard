import AppKit

/// Shotcard's mark: the corners of a screenshot selection, with the capture springing out of the last one as a card.
enum BrandMark {
    static let share: CGFloat = 0.68

    private static func corner(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat, arm: CGFloat, width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x + dx * arm, y: y))
        path.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x, y: y + dy * arm), radius: 2.4)
        path.addLine(to: CGPoint(x: x, y: y + dy * arm))
        return path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4).normalized()
    }

    private static func corners(width: CGFloat) -> CGPath {
        let near = 1 + width / 2, far = 23 - width / 2
        return Mark.joined([corner(near, near, 1, 1, arm: 5.4, width: width), corner(far, near, -1, 1, arm: 5.4, width: width),
                            corner(near, far, 1, -1, arm: 5.4, width: width)])
    }

    private static var card: CGPath { Mark.rounded(9.8, 11, 13.2, 12, 2.7) }

    /// The hills of a picture, kept inside the card.
    private static var hills: CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 9.8, y: 20.3))
        path.addLine(to: CGPoint(x: 13.2, y: 16.2))
        path.addQuadCurve(to: CGPoint(x: 14.5, y: 16.2), control: CGPoint(x: 13.85, y: 15.5))
        path.addLine(to: CGPoint(x: 16.6, y: 18.7))
        path.addLine(to: CGPoint(x: 17.5, y: 17.8))
        path.addQuadCurve(to: CGPoint(x: 18.8, y: 17.8), control: CGPoint(x: 18.15, y: 17.15))
        path.addLine(to: CGPoint(x: 23, y: 21.9))
        path.addLine(to: CGPoint(x: 23, y: 24))
        path.addLine(to: CGPoint(x: 9.8, y: 24))
        path.closeSubpath()
        return path.intersection(card, using: .winding)
    }

    static let layers = [MarkLayer(name: "picture", path: Mark.joined([hills, Mark.circle(19.4, 14.3, 1.35)])),
                         MarkLayer(name: "card", path: card, tone: .accent),
                         MarkLayer(name: "corners", path: corners(width: 2.8))]

    /// The same drawing for 18 points, with the detail that size can carry.
    static let menuLayers = [MarkLayer(name: "card", path: Mark.rounded(10.4, 11.6, 13, 11.6, 2.8).cutting(Mark.circle(19.2, 15.4, 1.5))),
                             MarkLayer(name: "corners", path: corners(width: 2.6))]

    static func menuBarImage(description: String) -> NSImage { Mark.menuBarImage(menuLayers, description: description) }
}
