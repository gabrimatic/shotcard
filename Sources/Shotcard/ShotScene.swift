import SwiftUI

/// Shotcard drawn in the three colours: a selection is dragged round a picture, its card springs in from the
/// corner, the picture is pasted somewhere else at once, and the card is swiped away.
struct ShotScene: View {
    var corner = CardCorner.bottomRight
    var showsCard = true

    var body: some View {
        LoopScene(duration: 8, still: 5.5) { [corner, showsCard] context, size, clock in
            Stage(size: size, clock: clock, mirrored: corner == .bottomLeft, showsCard: showsCard).draw(&context)
        }
    }
}

private struct Stage {
    let size: CGSize
    let clock: SceneClock
    /// Cards in the left corner: the whole scene is laid out the other way round.
    let mirrored: Bool
    let showsCard: Bool

    private static let cardSize = CGSize(width: 104, height: 70)

    private func place(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: mirrored ? size.width - x - width : x, y: y, width: width, height: height)
    }

    func draw(_ context: inout GraphicsContext) {
        let left = max(18, (size.width - 470) / 2)
        // Clear of the welcome window's close button.
        let page = place(left, 34, 158, 116), note = place(left + 180, 34, 134, 116)
        let shot = CGRect(x: page.minX + 24, y: page.minY + 25, width: 110, height: 66)

        // The page that is captured.
        context.window(page, clock: clock)
        context.line(at: CGPoint(x: page.minX + 24, y: page.maxY - 17), width: 74, clock.tone(0.28))
        context.capture(shot, clock: clock)

        // The selection grows under the crosshair, and flashes when it is taken.
        let drag = clock.ramp(0.7, 1.6), selecting = clock.pulse(0.6, 2.3, fade: 0.2)
        let frame = shot.insetBy(dx: -7, dy: -7)
        let selection = CGRect(x: frame.minX, y: frame.minY, width: frame.width * drag, height: frame.height * drag)
        if selecting > 0, drag > 0.02 {
            context.fill(selection, radius: 2, clock.tone(0.1 * selecting))
            context.corners(selection, clock.text.opacity(selecting))
            context.fill(selection, radius: 2, clock.text.opacity(0.5 * clock.pulse(1.65, 1.95, fade: 0.13)))
        }

        // The note it is pasted into, with the two keys that do it.
        context.window(note, clock: clock)
        for (row, width) in [88, 64].enumerated() { context.line(at: CGPoint(x: note.minX + 12, y: note.minY + 21 + CGFloat(row) * 9), width: CGFloat(width), clock.tone(row == 0 ? 0.5 : 0.28)) }
        let landed = clock.spring(3.5, 0.45), gone = clock.ramp(7.4, 7.8)
        if landed > 0.01 {
            var layer = context
            layer.opacity = min(1, landed) * (1 - gone)
            let target = CGRect(x: note.minX + 12, y: note.minY + 42, width: note.width - 24, height: 62)
            layer.capture(target.insetBy(dx: target.width * 0.5 * (1 - (0.86 + 0.14 * landed)), dy: target.height * 0.5 * (1 - (0.86 + 0.14 * landed))), clock: clock)
        }
        let keys = clock.pulse(2.7, 4.1, fade: 0.22)
        if keys > 0 {
            let press = clock.pulse(3.25, 3.65, fade: 0.12)
            for (index, key) in ["⌘", "V"].enumerated() {
                let cap = CGRect(x: note.midX - 31 + CGFloat(index) * 33, y: note.maxY - 13 + 2 * press, width: 29, height: 27)
                context.fill(cap, radius: 7, clock.ground.opacity(keys))
                context.fill(cap, radius: 7, clock.tone((0.14 + 0.16 * press) * keys))
                context.line(cap, radius: 7, clock.tone(0.4 * keys))
                context.draw(Text(key).font(Look.font(13, .medium)).foregroundStyle(clock.text.opacity(keys)), at: CGPoint(x: cap.midX, y: cap.midY))
            }
        }

        // The card springs in from its corner, shows its buttons under the pointer and is swiped away.
        let edge: CGFloat = mirrored ? -1 : 1
        let card = place(size.width - Self.cardSize.width - 14, size.height - Self.cardSize.height - 12, Self.cardSize.width, Self.cardSize.height)
        let arrived = clock.spring(1.9, 0.5), hover = clock.pulse(5.0, 6.15, fade: 0.18), swiped = clock.ramp(6.2, 6.75)
        if showsCard, arrived > 0.01, swiped < 1 {
            var layer = context
            layer.opacity = Double(min(1, arrived * 1.4) * (1 - swiped * swiped))
            layer.translateBy(x: edge * ((1 - arrived) * 60 + swiped * 124), y: 0)
            layer.fill(card, radius: 12, clock.ground)
            layer.fill(card, radius: 12, clock.tone(0.12))
            layer.line(card, radius: 12, clock.tone(0.34))
            layer.capture(card.insetBy(dx: 6, dy: 6), clock: clock, radius: 7)
            let copied = clock.pulse(2.2, 4.6, fade: 0.2)
            if copied > 0 { layer.check(at: CGPoint(x: card.minX + 17, y: card.minY + 17), clock: clock, opacity: copied) }
            if hover > 0 { layer.controls(in: card, clock: clock, opacity: hover) }
        }

        // The pointer: a crosshair while it selects, the arrow after that.
        let start = CGPoint(x: page.minX + 4, y: size.height - 14)
        let first = CGPoint(x: frame.minX, y: frame.minY), last = CGPoint(x: frame.maxX, y: frame.maxY)
        let rest = CGPoint(x: note.maxX - 22, y: note.maxY - 40), onCard = CGPoint(x: card.midX + 27, y: card.midY - 6)
        var at = mix(start, first, clock.ramp(0, 0.55))
        at = mix(at, last, drag)
        at = mix(at, rest, clock.ramp(2.2, 2.8))
        if showsCard {
            at = mix(at, onCard, clock.ramp(4.4, 5.0))
            at = mix(at, CGPoint(x: onCard.x + edge * 26, y: onCard.y), clock.ramp(6.2, 6.6))
        }
        at = mix(at, start, clock.ramp(7.1, 7.8))
        if clock.time > 0.2, clock.time < 2.1 { context.crosshair(at: at, clock: clock) } else { context.pointer(at: at, clock: clock) }
    }

    private func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }
}

private extension GraphicsContext {
    func window(_ rect: CGRect, clock: SceneClock) {
        fill(rect, radius: 9, clock.ground)
        fill(rect, radius: 9, clock.tone(0.07))
        line(rect, radius: 9, clock.tone(0.24))
        for dot in 0..<3 {
            fill(Path(ellipseIn: CGRect(x: rect.minX + 9 + CGFloat(dot) * 7, y: rect.minY + 8, width: 3.6, height: 3.6)), with: .color(clock.tone(0.45)))
        }
    }

    func line(at point: CGPoint, width: CGFloat, _ color: Color) {
        fill(CGRect(x: point.x, y: point.y, width: width, height: 3.4), radius: 1.7, color)
    }

    /// The picture that is captured: accent with hills and a sun, the card of the app's own icon.
    func capture(_ rect: CGRect, clock: SceneClock, radius: CGFloat = 5) {
        let shape = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
        fill(shape, with: .color(Look.accent))
        var inside = self
        inside.clip(to: shape)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y) }
        var hills = Path()
        hills.move(to: p(-0.02, 0.86))
        hills.addLine(to: p(0.27, 0.44))
        hills.addQuadCurve(to: p(0.35, 0.44), control: p(0.31, 0.38))
        hills.addLine(to: p(0.55, 0.74))
        hills.addLine(to: p(0.63, 0.63))
        hills.addQuadCurve(to: p(0.71, 0.63), control: p(0.67, 0.58))
        hills.addLine(to: p(1.02, 0.98))
        hills.addLine(to: p(1.02, 1.05))
        hills.addLine(to: p(-0.02, 1.05))
        hills.closeSubpath()
        inside.fill(hills, with: .color(Look.onAccent.opacity(0.92)))
        let r = rect.height * 0.105, sun = p(0.76, 0.3)
        inside.fill(Path(ellipseIn: CGRect(x: sun.x - r, y: sun.y - r, width: 2 * r, height: 2 * r)), with: .color(Look.onAccent.opacity(0.92)))
    }

    /// The corners of a screenshot selection.
    func corners(_ rect: CGRect, _ color: Color) {
        let arm = min(12, rect.width / 3, rect.height / 3)
        var path = Path()
        for (x, y, dx, dy) in [(rect.minX, rect.minY, 1, 1), (rect.maxX, rect.minY, -1, 1), (rect.minX, rect.maxY, 1, -1), (rect.maxX, rect.maxY, -1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            path.move(to: CGPoint(x: x + dx * arm, y: y))
            path.addLine(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x, y: y + dy * arm))
        }
        stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
    }

    func crosshair(at p: CGPoint, clock: SceneClock) {
        var cross = Path()
        for (dx, dy) in [(9, 0), (0, 9)] as [(CGFloat, CGFloat)] {
            cross.move(to: CGPoint(x: p.x - dx, y: p.y - dy))
            cross.addLine(to: CGPoint(x: p.x + dx, y: p.y + dy))
        }
        stroke(cross, with: .color(clock.ground), lineWidth: 4)
        stroke(cross, with: .color(clock.text), lineWidth: 1.6)
    }

    /// The check that says the capture is on the clipboard.
    func check(at p: CGPoint, clock: SceneClock, opacity: Double) {
        fill(Path(ellipseIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)), with: .color(Look.ink.opacity(0.85 * opacity)))
        var tick = Path()
        tick.move(to: CGPoint(x: p.x - 3.8, y: p.y + 0.4))
        tick.addLine(to: CGPoint(x: p.x - 1, y: p.y + 3.2))
        tick.addLine(to: CGPoint(x: p.x + 4.2, y: p.y - 3.2))
        stroke(tick, with: .color(Look.ice.opacity(opacity)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }

    /// The card's buttons, as it shows them under the pointer.
    func controls(in card: CGRect, clock: SceneClock, opacity: Double) {
        let base = Look.ink.opacity(0.8 * opacity), glyph = Look.ice.opacity(opacity)
        for x in [card.minX + 17, card.maxX - 17] {
            fill(Path(ellipseIn: CGRect(x: x - 7, y: card.minY + 10, width: 14, height: 14)), with: .color(base))
            fill(Path(ellipseIn: CGRect(x: x - 2, y: card.minY + 15, width: 4, height: 4)), with: .color(glyph))
        }
        let row = CGRect(x: card.midX - 30, y: card.maxY - 25, width: 60, height: 15)
        fill(row, radius: 7.5, base)
        for index in 0..<4 { fill(Path(ellipseIn: CGRect(x: row.minX + 8.5 + CGFloat(index) * 13, y: row.midY - 2.2, width: 4.4, height: 4.4)), with: .color(glyph)) }
        let copy = CGRect(x: card.midX - 19, y: card.midY - 11, width: 38, height: 15)
        fill(copy, radius: 7.5, Look.ink.opacity(0.9 * opacity))
        line(at: CGPoint(x: copy.midX - 9, y: copy.midY - 1.7), width: 18, glyph)
    }
}
