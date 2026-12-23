import AppKit
import Observation

/// A short confirmation shown on the card after an action.
struct CardFeedback: Equatable, Sendable {
    var symbol: String
    var text: String
    var isError = false

    static let copied = CardFeedback(symbol: "checkmark.circle.fill", text: "Copied")
    static func copiedText(lines: Int) -> CardFeedback {
        CardFeedback(symbol: "text.badge.checkmark", text: lines == 1 ? "Copied 1 line" : "Copied \(lines) lines")
    }
    static let saved = CardFeedback(symbol: "checkmark.circle.fill", text: "Saved")
    static func failed(_ text: String) -> CardFeedback { CardFeedback(symbol: "exclamationmark.triangle", text: text, isError: true) }
}

/// How a card leaves the stack. Each has its own exit motion.
enum CardExit: Equatable, Sendable {
    case none, swipe, fade, trash, dropped
}

@MainActor @Observable
final class CardModel: Identifiable {
    var capture: Capture
    nonisolated let id: UUID
    /// Nil while recognition runs or when it is off.
    var recognition: Recognition?
    /// What Apple Intelligence saw. Nil while it looks, or when it is off.
    var insight: ShotInsight?
    /// The model is looking at the screenshot right now. The card keeps a place for what it will add,
    /// so the tools do not shift under the pointer when the answer arrives.
    var looking = false
    /// The fix for an error in the screenshot is open on the card.
    var showsFix = false
    var feedback: CardFeedback?
    /// The capture went on the clipboard just now. The card says so for a moment when it arrives.
    var justCopied = false
    /// Something was started with the file and is not done: a pin, a move to the Trash, a Save panel. A
    /// second click waits for the first.
    var acting = false
    /// Being dragged out right now.
    var lifted = false
    /// Horizontal offset from a two-finger swipe, in points, signed toward the screen edge.
    var swipeOffset: CGFloat = 0
    var exit: CardExit = .none
    /// The swipe is past the dismiss threshold; the card dims a little to say so.
    var swipeArmed = false

    init(capture: Capture) {
        self.capture = capture
        id = capture.id
    }
}

/// The stack of recent captures in the corner. The newest card is in front; up to two older
/// ones peek out behind it. With the pointer on the stack it fans out into a column.
@MainActor @Observable
final class StackModel {
    var cards: [CardModel] = []
    var expanded = false
    var hoveredID: UUID? { didSet { if hoveredID != oldValue { resolvePointed() } } }
    var pointerInside = false
    /// The control under the pointer. SwiftUI sees no hover in a panel that never becomes key, so the
    /// controls report where they are, and the one under the pointer is found here. Only a change of
    /// control reaches the views, never every move of the pointer.
    struct Pointed: Equatable {
        var card: UUID
        var label: String
    }
    private(set) var pointed: Pointed?
    /// Where the pointer is over the stack, in the panel's SwiftUI coordinates (origin top left), or nil
    /// when it is not on a card.
    @ObservationIgnored var pointer: CGPoint? { didSet { if pointer != oldValue { resolvePointed() } } }
    @ObservationIgnored private var places: [UUID: [String: CGRect]] = [:]
    var corner: CardCorner = .bottomRight
    var policy = MotionPolicy()
    var reduceTransparency = false
    var increaseContrast = false
    /// VoiceOver users cannot hover; with VoiceOver on, card actions stay visible.
    var voiceOver = false
    var gifskiInstalled = false
    /// Extra room between the card margin and the physical screen edge (a Dock on that side),
    /// so a card swiped off is never clipped short of the edge.
    var edgeExtra: CGFloat = 0
    /// A swiped card is springing back over the one it uncovered. Until it lands, that card
    /// keeps its picture, so nothing fades out in plain view.
    var settlingSwipe = false

    /// Cards are moving into new places. Until they rest no control shows, so a second click never lands on
    /// the button of a card that has just slid under the pointer.
    var shifting = false { didSet { if shifting != oldValue { resolvePointed() } } }

    /// Front first.
    var ordered: [CardModel] { cards.reversed() }

    func depth(of card: CardModel) -> Int { ordered.firstIndex { $0 === card } ?? 0 }

    func card(_ id: UUID?) -> CardModel? { cards.first { $0.id == id } }

    func revealsControls(_ card: CardModel) -> Bool {
        if voiceOver { return true }
        guard hoveredID == card.id, card.swipeOffset == 0, !shifting else { return false }
        return expanded || cards.count == 1 || depth(of: card) == 0
    }

    /// A control says where it sits in the panel, or that it left the card.
    func place(_ label: String, of card: UUID, at frame: CGRect?) {
        guard self.card(card) != nil else { return }
        places[card, default: [:]][label] = frame
        resolvePointed()
    }

    func forget(_ card: UUID) { places[card] = nil }

    func resolvePointed() {
        var found: Pointed?
        if let pointer, let card = card(hoveredID), revealsControls(card), !card.showsFix,
           let label = places[card.id]?.first(where: { $0.value.contains(pointer) })?.key {
            found = Pointed(card: card.id, label: label)
        }
        if found != pointed { pointed = found }
    }
}

/// Geometry of the stack, shared by the SwiftUI view, the panel's size and hit testing.
enum StackLayout {
    static let cardSize = CGSize(width: 280, height: 188)
    static let cornerRadius: CGFloat = 22
    static let inset: CGFloat = 8
    /// Room around the cards for the glass shadow.
    static let margin: CGFloat = 28
    /// How far a card's shadow and glass edge reach past its frame; its mask leaves this much room.
    static let shadowReach: CGFloat = 24
    static let peek: CGFloat = 9
    static let spacing: CGFloat = 10
    static let maxCards = 4
    static let maxPeeking = 2

    /// How many cards fit a display when they fan out, so the oldest never leaves the top of a low one.
    static func capacity(visibleHeight: CGFloat) -> Int {
        min(maxCards, max(1, Int((visibleHeight - screenInset + spacing) / (cardSize.height + spacing))))
    }

    /// Distance from the screen's visible edges.
    static let screenInset: CGFloat = 14

    struct Placement: Equatable {
        var lift: CGFloat
        var scale: CGFloat
        var opacity: Double
    }

    /// Where the card at `depth` (0 is the front) sits, measured up from the front card.
    static func placement(depth: Int, expanded: Bool) -> Placement {
        if expanded {
            return Placement(lift: CGFloat(depth) * (cardSize.height + spacing), scale: 1, opacity: 1)
        }
        let d = min(depth, maxPeeking)
        return Placement(lift: CGFloat(d) * peek, scale: 1 - CGFloat(d) * 0.05, opacity: depth > maxPeeking ? 0 : 1)
    }

    /// How much of a card shows, from its top. In the collapsed deck a card behind another shows
    /// only its sliver plus the few points hidden under the front card's rounded corners, so
    /// translucent glass never stacks on glass. Fanned out, or with the card in front swiped
    /// aside, it shows in full. One formula for both states, so the spring interpolates it.
    static func visibleHeight(depth: Int, expanded: Bool, frontSwiping: Bool) -> CGFloat {
        guard depth > 0, !frontSwiping else { return cardSize.height }
        let mine = placement(depth: depth, expanded: expanded)
        let ahead = placement(depth: depth - 1, expanded: expanded)
        let gap = (mine.lift - ahead.lift) / max(mine.scale, 0.01)
        return min(cardSize.height, max(0, gap) + 10)
    }

    static func panelSize(count: Int, expanded: Bool, edgeExtra: CGFloat = 0) -> CGSize {
        let n = max(count, 1)
        let height: CGFloat
        if expanded {
            height = CGFloat(n) * cardSize.height + CGFloat(n - 1) * spacing
        } else {
            height = cardSize.height + CGFloat(min(n - 1, maxPeeking)) * peek
        }
        return CGSize(width: cardSize.width + margin * 2 + edgeExtra, height: height + margin * 2)
    }

    /// The gap between the visible frame and the physical screen edge on the cards' side.
    static func edgeExtra(visibleFrame: CGRect, screenFrame: CGRect?, corner: CardCorner) -> CGFloat {
        guard let screenFrame else { return 0 }
        let gap = corner == .bottomRight ? screenFrame.maxX - visibleFrame.maxX : visibleFrame.minX - screenFrame.minX
        return max(0, gap.rounded())
    }

    /// Whether a point in panel coordinates (origin bottom-left) is on the stack: a card, a peeking
    /// card behind it, or the gap between fanned-out cards. The margin around the stack is not.
    static func contains(_ point: CGPoint, count: Int, expanded: Bool, leadingExtra: CGFloat = 0) -> Bool {
        guard count > 0 else { return false }
        let x = point.x - margin - leadingExtra, y = point.y - margin
        guard x >= 0, x <= cardSize.width, y >= 0 else { return false }
        let height = expanded
            ? CGFloat(count) * cardSize.height + CGFloat(count - 1) * spacing
            : cardSize.height + CGFloat(min(count - 1, maxPeeking)) * peek
        return y <= height
    }

    /// Which card is under a point in panel coordinates (origin bottom-left).
    static func depth(at point: CGPoint, count: Int, expanded: Bool, leadingExtra: CGFloat = 0) -> Int? {
        guard count > 0 else { return nil }
        let x = point.x - margin - leadingExtra, y = point.y - margin
        guard x >= 0, x <= cardSize.width, y >= 0 else { return nil }
        if !expanded { return y <= cardSize.height + CGFloat(min(count - 1, maxPeeking)) * peek ? 0 : nil }
        let slot = Int(y / (cardSize.height + spacing))
        let within = y - CGFloat(slot) * (cardSize.height + spacing)
        guard slot < count, within <= cardSize.height else { return nil }
        return slot
    }

    /// The panel's frame on a screen, pinned to the chosen bottom corner of its visible frame
    /// (clear of the Dock, menu bar and Stage Manager strip).
    static func panelFrame(size: CGSize, visibleFrame: CGRect, corner: CardCorner, edgeExtra: CGFloat = 0) -> CGRect {
        let x: CGFloat
        switch corner {
        case .bottomRight: x = visibleFrame.maxX - screenInset - cardSize.width - margin
        case .bottomLeft: x = visibleFrame.minX + screenInset - margin - edgeExtra
        }
        let y = visibleFrame.minY + screenInset - margin
        return CGRect(x: x, y: y, width: size.width, height: size.height).integral
    }
}

/// Turns two-finger scroll events into a horizontal swipe that follows the fingers 1:1.
///
/// - A mouse wheel (no precise deltas) never swipes.
/// - Momentum from an earlier scroll is ignored.
/// - A gesture that starts mostly vertical is left alone for its whole length.
/// - Pulling away from the screen edge rubber-bands.
struct SwipeTracker {
    enum Output: Equatable {
        case ignored
        case moved(offset: CGFloat, crossed: Bool?)
        case ended(dismiss: Bool)
    }

    var width: CGFloat = StackLayout.cardSize.width
    var thresholdFraction: CGFloat = 0.35
    var flickVelocity: CGFloat = 700

    private(set) var travel: CGFloat = 0
    private(set) var tracking = false
    private var axisLocked: Bool? // true: horizontal, false: vertical
    private var armed = false
    /// Set by `cancel()`: the rest of the current gesture is ignored.
    private(set) var suspended = false
    private var samples: [(t: TimeInterval, dx: CGFloat)] = []

    var threshold: CGFloat { width * thresholdFraction }

    /// Offset toward the screen edge, with a rubber band the other way.
    var offset: CGFloat { travel >= 0 ? travel : -Self.rubberBand(-travel, limit: 48) }

    static func rubberBand(_ x: CGFloat, limit: CGFloat) -> CGFloat {
        (1 - 1 / (x * 0.55 / limit + 1)) * limit
    }

    /// - Parameters:
    ///   - towardEdge: +1 when the card leaves to the right, -1 to the left.
    ///   - inverted: `isDirectionInvertedFromDevice` (natural scrolling).
    mutating func handle(phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, dx: CGFloat, dy: CGFloat,
                         precise: Bool, inverted: Bool, towardEdge: CGFloat, time: TimeInterval) -> Output {
        guard precise else { return .ignored }
        if phase.isEmpty { return .ignored } // momentum, or a legacy wheel
        if phase.contains(.began) || phase.contains(.mayBegin) {
            reset()
            suspended = false
            if phase.contains(.mayBegin) { return .ignored }
        }
        if suspended {
            if phase.contains(.ended) || phase.contains(.cancelled) { suspended = false }
            return .ignored
        }
        if phase.contains(.cancelled) {
            let was = tracking
            reset()
            return was ? .ended(dismiss: false) : .ignored
        }
        if phase.contains(.ended) {
            guard tracking else { reset(); return .ignored }
            let v = velocity()
            let dismiss = travel >= threshold || (v >= flickVelocity && travel > 12)
            reset()
            return .ended(dismiss: dismiss)
        }
        // Began or changed.
        if axisLocked == nil {
            if abs(dx) < 0.5 && abs(dy) < 0.5 { return .ignored }
            axisLocked = abs(dx) >= abs(dy)
        }
        guard axisLocked == true else { return .ignored }
        tracking = true
        // With natural scrolling the delta already follows the fingers.
        let finger = (inverted ? dx : -dx) * towardEdge
        travel += finger
        samples.append((time, finger))
        samples.removeAll { time - $0.t > 0.08 }
        var crossed: Bool?
        if !armed && travel >= threshold { armed = true; crossed = true }
        else if armed && travel < threshold { armed = false; crossed = false }
        return .moved(offset: offset, crossed: crossed)
    }

    private func velocity() -> CGFloat {
        guard let first = samples.first, let last = samples.last, last.t > first.t else {
            return samples.last.map { $0.dx / 0.016 } ?? 0
        }
        let total = samples.dropFirst().reduce(0) { $0 + $1.dx }
        return total / CGFloat(last.t - first.t)
    }

    /// Drops the gesture in progress; its remaining events are ignored until the next one begins.
    mutating func cancel() {
        reset()
        suspended = true
    }

    private mutating func reset() {
        travel = 0
        tracking = false
        axisLocked = nil
        armed = false
        samples = []
    }
}
