import SwiftUI

/// A drawing that plays in a loop, for the welcome window and Settings: the product doing its one thing,
/// in the three colours. It draws from the time alone, so any moment looks the same on every run, and
/// it stops while nobody can see it. Reduce Motion shows one still.
struct LoopScene: View {
    let duration: Double
    /// The moment Reduce Motion shows.
    let still: Double
    let draw: (inout GraphicsContext, CGSize, SceneClock) -> Void
    @State private var start = Date.now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var windowState
    @Environment(\.colorScheme) private var scheme

    init(duration: Double, still: Double, draw: @escaping (inout GraphicsContext, CGSize, SceneClock) -> Void) {
        self.duration = duration
        self.still = still
        self.draw = draw
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || windowState == .inactive)) { timeline in
            Canvas { context, size in
                // SwiftUI keeps only the part of a canvas that is drawn on, and can place it a few points off for
                // a frame when the drawing grows past it. Painting all of it first, unseen, holds it still.
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Look.ground.opacity(0.01)))
                let elapsed = timeline.date.timeIntervalSince(start).truncatingRemainder(dividingBy: duration)
                draw(&context, size, SceneClock(time: reduceMotion ? still : elapsed, dark: scheme == .dark))
            }
        }
    }
}

/// The moment a scene draws, and the easing its parts share.
struct SceneClock {
    let time: Double
    let dark: Bool

    /// 0 before `from`, 1 after `to`, eased between.
    func ramp(_ from: Double, _ to: Double) -> CGFloat {
        guard to > from else { return time >= to ? 1 : 0 }
        let t = min(max((time - from) / (to - from), 0), 1)
        return CGFloat(t * t * (3 - 2 * t))
    }

    /// Rises over `fade` at `from` and falls over `fade` before `to`.
    func pulse(_ from: Double, _ to: Double, fade: Double = 0.3) -> CGFloat {
        min(ramp(from, from + fade), 1 - ramp(to - fade, to))
    }

    /// A soft landing with a slight overshoot, for things that spring in at `from`.
    func spring(_ from: Double, _ length: Double = 0.5) -> CGFloat {
        let t = (time - from) / length
        guard t > 0 else { return 0 }
        guard t < 1.6 else { return 1 }
        return CGFloat(1 - exp(-6 * t) * cos(5.2 * t))
    }

    var text: Color { dark ? Look.ice : Look.ink }
    var ground: Color { dark ? Look.ink : Color(nsColor: Look.paperNS) }
    func tone(_ alpha: Double) -> Color { text.opacity(alpha) }
}

extension GraphicsContext {
    func fill(_ rect: CGRect, radius: CGFloat, _ color: Color) {
        fill(Path(roundedRect: rect, cornerRadius: radius, style: .continuous), with: .color(color))
    }

    func line(_ rect: CGRect, radius: CGFloat, _ color: Color, width: CGFloat = 1) {
        stroke(Path(roundedRect: rect.insetBy(dx: width / 2, dy: width / 2), cornerRadius: radius, style: .continuous), with: .color(color), lineWidth: width)
    }

    /// The Mac's arrow pointer, tip at `point`.
    func pointer(at point: CGPoint, scale: CGFloat = 1, clock: SceneClock) {
        var arrow = Path()
        for (index, p) in [(0, 0), (0, 16.5), (3.9, 12.9), (6.4, 18.6), (9, 17.5), (6.5, 11.9), (11.7, 11.7)].enumerated() {
            let target = CGPoint(x: point.x + p.0 * scale, y: point.y + p.1 * scale)
            if index == 0 { arrow.move(to: target) } else { arrow.addLine(to: target) }
        }
        arrow.closeSubpath()
        stroke(arrow, with: .color(clock.ground), style: StrokeStyle(lineWidth: 2.6, lineJoin: .round))
        fill(arrow, with: .color(clock.text))
    }

    /// A window drawn as lines: title dots and rows of text.
    func miniWindow(_ rect: CGRect, clock: SceneClock, accent: Bool = false, opacity: Double = 1) {
        fill(rect, radius: 6, clock.ground.opacity(opacity))
        fill(rect, radius: 6, clock.tone(0.1 * opacity))
        line(rect, radius: 6, accent ? Look.accent.opacity(opacity) : clock.tone(0.3 * opacity), width: accent ? 1.6 : 1)
        for dot in 0..<3 {
            fill(Path(ellipseIn: CGRect(x: rect.minX + 6 + CGFloat(dot) * 5.5, y: rect.minY + 6, width: 3, height: 3)), with: .color(clock.tone(0.5 * opacity)))
        }
        let rows: [CGFloat] = [0.78, 0.56, 0.7, 0.4]
        for (row, share) in rows.enumerated() {
            let y = rect.minY + 17 + CGFloat(row) * 8
            guard y + 3 < rect.maxY - 5 else { break }
            fill(CGRect(x: rect.minX + 7, y: y, width: (rect.width - 14) * share, height: 3), radius: 1.5, clock.tone((row == 0 ? 0.55 : 0.28) * opacity))
        }
    }
}
