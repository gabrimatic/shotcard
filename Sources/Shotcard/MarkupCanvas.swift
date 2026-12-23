import AppKit
import SwiftUI

/// Draws the picture scaled to fit, turns drags into marks, and lets a mark be picked up again: its
/// handles reshape it, a drag on it moves it, and Delete removes it.
final class MarkupCanvas: NSView, NSTextFieldDelegate, NSUserInterfaceValidations {
    let document: MarkupDocument
    /// Esc with nothing left to back out of: the editor's Cancel.
    var onCancel: () -> Void = {}
    /// Copies the edited image (Edit > Copy, Command-C). Set by the editor.
    var onCopy: () -> Void = {}

    /// What the pressed button is doing, in image pixels.
    private enum Gesture {
        case draw(from: CGPoint)
        case move(Annotation, from: CGPoint)
        case pull(Annotation, Annotation.Handle)
        case newCrop(from: CGPoint)
        case moveCrop(CGRect, from: CGPoint)
        case pullCrop(CGRect, Annotation.Handle)
    }
    private var gesture: Gesture?
    private var dragged = false
    /// The mark being drawn right now.
    private var draft: Annotation?
    private var hovered: UUID?
    private var base: (image: CGImage, region: CGRect, size: CGSize)?

    /// The text being typed: a field over the picture, where it will be drawn, and the mark it changes.
    private struct Typing {
        let field: NSTextField
        var at: CGPoint
        let mark: Annotation?
        let tool: MarkupTool
    }
    private var typing: Typing? { didSet { document.editingText = typing != nil } }
    private var isEditingText: Bool { typing != nil }

    private static let margin: CGFloat = 20
    private static let handleReach: CGFloat = 9

    init(document: MarkupDocument) {
        self.document = document
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Screenshot being annotated")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The canvas takes the keyboard as soon as it is in a window, so the tool keys and Esc work
    /// the moment the editor opens, without a click first.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window, window.firstResponder == nil || window.firstResponder === window { window.makeFirstResponder(self) }
    }

    /// The toolbar changed something: the tool, the style, the marks or what is picked.
    func refresh() {
        // A tool picked in the toolbar ends the typing. A new colour or size goes into the field.
        if let typing, document.tool != typing.tool { commitText() }
        placeField()
        needsDisplay = true
        let marks = document.content.marks
        setAccessibilityValue([marks.isEmpty ? "No marks" : marks.count == 1 ? "1 mark" : "\(marks.count) marks",
                               document.selected.map { "\($0.name) selected" }].compactMap { $0 }.joined(separator: ", "))
    }

    // MARK: Geometry

    /// The part of the picture on show: all of it while cropping, and what the crop keeps otherwise.
    private var region: CGRect { document.tool == .crop ? document.full : document.content.crop ?? document.full }

    /// The picture's rectangle in view coordinates. A capture shows at its own size when it fits, and a
    /// very small one is enlarged, so there is something to aim at.
    private var imageRect: CGRect {
        let size = region.size, native = document.nativeScale
        guard size.width > 0, size.height > 0 else { return bounds }
        var area = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        // Room for the bar with the crop's size and buttons, so it never covers the edge being pulled.
        if document.tool == .crop { area.size.height = max(40, area.height - 48) }
        let enlarge = min(4, max(1, 320 / max(size.width * native, size.height * native)))
        let scale = max(0.01, min(area.width / size.width, area.height / size.height, native * enlarge))
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h).integral
    }

    private var scale: CGFloat { imageRect.width / max(region.width, 1) }

    private func toImage(_ p: CGPoint, clamped: Bool = true) -> CGPoint {
        let r = imageRect, region = region, scale = scale
        let q = clamped ? CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY)) : p
        return CGPoint(x: region.minX + (q.x - r.minX) / scale, y: region.minY + (q.y - r.minY) / scale)
    }

    private func toView(_ p: CGPoint) -> CGPoint {
        let r = imageRect, region = region, scale = scale
        return CGPoint(x: r.minX + (p.x - region.minX) * scale, y: r.minY + (p.y - region.minY) * scale)
    }

    private func toView(_ rect: CGRect) -> CGRect {
        CGRect(origin: toView(rect.origin), size: CGSize(width: rect.width * scale, height: rect.height * scale))
    }

    override func layout() {
        super.layout()
        placeField()
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        needsDisplay = true
    }

    // MARK: Drawing

    private var shown: MarkupDocument.Content { document.live ?? document.content }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let r = imageRect, region = region
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 6), blur: 24, color: Look.inkNS.withAlphaComponent(0.28).cgColor)
        context.setFillColor(Look.groundNS.cgColor)
        context.fill(r)
        context.restoreGState()

        context.saveGState()
        context.clip(to: r)
        let picture = scaledPicture(region, size: r.size)
        MarkupRenderer.drawImage(picture, in: r, context: context, quality: inLiveResize ? .low : .none)
        context.translateBy(x: r.minX - region.minX * scale, y: r.minY - region.minY * scale)
        context.scaleBy(x: scale, y: scale)
        for mark in shown.marks where mark.id != typing?.mark?.id { document.renderer.draw(mark, in: context) }
        if let draft { document.renderer.draw(draft, in: context) }
        context.restoreGState()

        if document.tool == .crop {
            drawCrop(toView(shown.crop ?? document.full), over: r, in: context)
        } else if typing == nil {
            if let hovered, hovered != document.selection, let mark = shown.marks.first(where: { $0.id == hovered }) { drawOutline(of: mark, faint: true, in: context) }
            if let mark = shown.marks.first(where: { $0.id == document.selection }) {
                drawOutline(of: mark, faint: false, in: context)
                for handle in handles(of: mark) { drawHandle(at: toView(handle.point), in: context) }
            }
        }
    }

    /// The picture at the size it is on screen, drawn once and kept. Scaling a whole Retina screenshot for
    /// every step of a drag would make the drag stutter.
    private func scaledPicture(_ region: CGRect, size: CGSize) -> CGImage {
        let backing = window?.backingScaleFactor ?? 2
        let pixels = CGSize(width: (size.width * backing).rounded(), height: (size.height * backing).rounded())
        if let base, base.region == region, base.size == pixels || inLiveResize { return base.image }
        let image = document.renderer.image
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        let sx = pixels.width / region.width, sy = pixels.height / region.height
        context.interpolationQuality = .high
        // Not flipped here: the picture's bottom is at zero.
        context.draw(image, in: CGRect(x: -region.minX * sx, y: -(document.full.maxY - region.maxY) * sy, width: document.full.width * sx, height: document.full.height * sy))
        guard let scaled = context.makeImage() else { return image }
        base = (scaled, region, pixels)
        return scaled
    }

    /// A line round a mark: accent on a wider ice one, so it shows on any picture.
    private func drawOutline(of mark: Annotation, faint: Bool, in context: CGContext) {
        // An arrow has its two ends to show that it is picked. A line round it would only be in the way.
        if case .arrow = mark.shape, !faint { return }
        let rect = toView(document.renderer.bounds(of: mark)).insetBy(dx: -3, dy: -3)
        for (color, width) in [(Look.paperNS.withAlphaComponent(faint ? 0.5 : 0.9), 3), (Look.accentNS.withAlphaComponent(faint ? 0.6 : 1), 1.25)] as [(NSColor, CGFloat)] {
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(width)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: min(4, rect.width / 2, rect.height / 2), cornerHeight: min(4, rect.width / 2, rect.height / 2), transform: nil))
            context.strokePath()
        }
    }

    private func drawHandle(at p: CGPoint, in context: CGContext) {
        context.saveGState()
        context.setShadow(offset: .zero, blur: 3, color: Look.inkNS.withAlphaComponent(0.4).cgColor)
        context.setFillColor(Look.paperNS.cgColor)
        context.fillEllipse(in: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
        context.restoreGState()
        context.setFillColor(Look.accentNS.cgColor)
        context.fillEllipse(in: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7))
    }

    /// The part that goes is dimmed, and the part that stays has the corners of a screenshot selection.
    private func drawCrop(_ keep: CGRect, over all: CGRect, in context: CGContext) {
        context.addRect(all)
        context.addRect(keep)
        context.setFillColor(Look.inkNS.withAlphaComponent(0.6).cgColor)
        context.fillPath(using: .evenOdd)
        if gesture != nil {
            context.setStrokeColor(Look.iceNS.withAlphaComponent(0.45).cgColor)
            context.setLineWidth(1)
            for third in [1, 2] as [CGFloat] {
                context.move(to: CGPoint(x: keep.minX + keep.width * third / 3, y: keep.minY))
                context.addLine(to: CGPoint(x: keep.minX + keep.width * third / 3, y: keep.maxY))
                context.move(to: CGPoint(x: keep.minX, y: keep.minY + keep.height * third / 3))
                context.addLine(to: CGPoint(x: keep.maxX, y: keep.minY + keep.height * third / 3))
            }
            context.strokePath()
        }
        let arm = min(18, keep.width / 3, keep.height / 3)
        let path = CGMutablePath()
        path.addRect(keep)
        let corners = CGMutablePath()
        for (x, y, dx, dy) in [(keep.minX, keep.minY, 1, 1), (keep.maxX, keep.minY, -1, 1), (keep.minX, keep.maxY, 1, -1), (keep.maxX, keep.maxY, -1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            corners.move(to: CGPoint(x: x + dx * arm, y: y))
            corners.addLine(to: CGPoint(x: x, y: y))
            corners.addLine(to: CGPoint(x: x, y: y + dy * arm))
        }
        for handle in Annotation.handles(of: keep) {
            guard case .edge(let x, let y) = handle.handle, x == 0 || y == 0 else { continue }
            let half = arm / 2
            corners.move(to: CGPoint(x: handle.point.x - (x == 0 ? half : 0), y: handle.point.y - (y == 0 ? half : 0)))
            corners.addLine(to: CGPoint(x: handle.point.x + (x == 0 ? half : 0), y: handle.point.y + (y == 0 ? half : 0)))
        }
        for (shape, color, width) in [(path, Look.iceNS.withAlphaComponent(0.8), 1), (corners, Look.inkNS, 6), (corners, Look.iceNS, 3.5)] as [(CGPath, NSColor, CGFloat)] {
            context.addPath(shape)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
        }
    }

    // MARK: What is under the pointer

    /// The front mark at a point in the view.
    private func mark(at p: CGPoint) -> Annotation? {
        let q = toImage(p, clamped: false), slack = 5 / scale
        return document.content.marks.last { document.renderer.hits($0, at: q, slack: slack) }
    }

    /// The handles there is room for: a thin rectangle has only its corners.
    private func handles(of mark: Annotation) -> [(handle: Annotation.Handle, point: CGPoint)] {
        guard let rect = mark.rect else { return mark.handles }
        let wide = rect.width * scale > 48, high = rect.height * scale > 48
        return mark.handles.filter {
            if case .edge(let x, let y) = $0.handle { x == 0 ? wide : y == 0 ? high : true } else { true }
        }
    }

    private func handle(of mark: Annotation, at p: CGPoint) -> Annotation.Handle? {
        handles(of: mark).map { ($0.handle, hypot(toView($0.point).x - p.x, toView($0.point).y - p.y)) }
            .filter { $0.1 <= Self.handleReach }.min { $0.1 < $1.1 }?.0
    }

    /// The crop's edges can be held anywhere along them, not only in the middle.
    private func cropHandle(at p: CGPoint) -> Annotation.Handle? {
        let r = toView(shown.crop ?? document.full), reach = Self.handleReach
        guard r.insetBy(dx: -reach, dy: -reach).contains(p) else { return nil }
        let x = abs(p.x - r.minX) <= reach ? -1 : abs(p.x - r.maxX) <= reach ? 1 : 0
        let y = abs(p.y - r.minY) <= reach ? -1 : abs(p.y - r.maxY) <= reach ? 1 : 0
        return x == 0 && y == 0 ? nil : .edge(x, y)
    }

    private func cursor(at p: CGPoint) -> NSCursor {
        func resize(_ x: Int, _ y: Int) -> NSCursor {
            var position: NSCursor.FrameResizePosition = .top
            switch (x, y) {
            case (0, -1): position = .top
            case (0, _): position = .bottom
            case (-1, 0): position = .left
            case (_, 0): position = .right
            case (-1, -1): position = .topLeft
            case (_, -1): position = .topRight
            case (-1, _): position = .bottomLeft
            default: position = .bottomRight
            }
            return .frameResize(position: position, directions: .all)
        }
        if let typing, typing.field.frame.contains(p) { return .iBeam }
        if document.tool == .crop {
            if case .edge(let x, let y)? = cropHandle(at: p) { return resize(x, y) }
            if document.content.crop != nil, toView(shown.crop ?? document.full).contains(p) { return .openHand }
            return imageRect.contains(p) ? .crosshair : .arrow
        }
        if let selected = document.selected {
            switch handle(of: selected, at: p) {
            case .edge(let x, let y)?: return resize(x, y)
            case .some: return .pointingHand
            case nil: break
            }
            if document.renderer.hits(selected, at: toImage(p, clamped: false), slack: 5 / scale) { return .openHand }
        }
        if document.tool == .select { return mark(at: p) == nil ? .arrow : .openHand }
        guard imageRect.contains(p) else { return .arrow }
        return document.tool == .text ? .iBeam : .crosshair
    }

    private func pointerMoved(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        cursor(at: p).set()
        let under = document.tool == .select ? mark(at: p)?.id : nil
        if under != hovered { hovered = under; needsDisplay = true }
    }

    override func mouseEntered(with event: NSEvent) { pointerMoved(event) }
    override func mouseMoved(with event: NSEvent) { pointerMoved(event) }
    override func cursorUpdate(with event: NSEvent) { pointerMoved(event) }
    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        if hovered != nil { hovered = nil; needsDisplay = true }
    }

    // MARK: Pointer

    override func mouseDown(with event: NSEvent) {
        let wasTyping = isEditingText
        commitText()
        window?.makeFirstResponder(self)
        guard document.busy == nil else { return }
        let p = convert(event.locationInWindow, from: nil), q = toImage(p, clamped: false)
        dragged = false
        gesture = nil
        if document.tool == .crop { return beginCrop(at: p, q) }

        if let selected = document.selected {
            if let handle = handle(of: selected, at: p) { gesture = .pull(selected, handle); return }
            if document.renderer.hits(selected, at: q, slack: 5 / scale) {
                if event.clickCount == 2, selected.text != nil { return beginText(selected) }
                gesture = .move(selected, from: q)
                NSCursor.closedHand.set()
                return
            }
        }
        switch document.tool {
        case .select:
            let under = mark(at: p)
            document.selection = under?.id
            if let under {
                gesture = .move(under, from: q)
                NSCursor.closedHand.set()
            }
        case .text:
            if let under = mark(at: p), under.text != nil {
                document.selection = under.id
                beginText(under)
            } else if wasTyping {
                // The click only ended the text before it.
                document.selection = nil
            } else if imageRect.contains(p) {
                document.selection = nil
                beginText(at: p)
            }
        default:
            // A mark may start a little outside, to run right up to the edge.
            guard imageRect.insetBy(dx: -Self.margin / 2, dy: -Self.margin / 2).contains(p) else { document.selection = nil; return }
            gesture = .draw(from: toImage(p))
        }
        needsDisplay = true
    }

    private func beginCrop(at p: CGPoint, _ q: CGPoint) {
        let crop = document.content.crop ?? document.full
        if let handle = cropHandle(at: p) {
            gesture = .pullCrop(crop, handle)
        } else if document.content.crop != nil, crop.contains(q) {
            gesture = .moveCrop(crop, from: q)
            NSCursor.closedHand.set()
        } else if imageRect.contains(p) {
            gesture = .newCrop(from: toImage(p))
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesture else { return }
        dragged = true
        let p = convert(event.locationInWindow, from: nil)
        let q = toImage(p, clamped: false), inside = toImage(p)
        // Shift keeps arrows at 45° steps, rectangles square and a move on one axis.
        let shift = event.modifierFlags.contains(.shift)
        var next = document.content
        func put(_ mark: Annotation) {
            guard let index = next.marks.firstIndex(where: { $0.id == mark.id }) else { return }
            next.marks[index] = mark
        }
        switch gesture {
        case .draw(let start):
            document.selection = nil
            let end = shift ? Self.constrained(from: start, to: inside, tool: document.tool) : inside
            var mark = Annotation(tool: document.tool, from: start, to: end, color: document.activeColor, size: document.activeSize)
            if let draft { mark.id = draft.id }
            draft = mark
        case .move(let original, let start):
            var d = CGSize(width: q.x - start.x, height: q.y - start.y)
            if shift { if abs(d.width) > abs(d.height) { d.height = 0 } else { d.width = 0 } }
            put(original.moved(by: held(d, original)))
        case .pull(let original, let handle):
            var end = inside
            if shift, case .arrow(let a, let b) = original.shape { end = Self.constrained(from: handle == .from ? b : a, to: inside, tool: .arrow) }
            put(original.pulled(handle, to: end))
        case .newCrop(let start):
            guard hypot(inside.x - start.x, inside.y - start.y) * scale > 6 else { break }
            let end = shift ? Self.constrained(from: start, to: inside, tool: .crop) : inside
            next.crop = document.crop(to: CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y)))
        case .moveCrop(let original, let start):
            let full = document.full
            next.crop = document.crop(to: CGRect(x: min(max(original.minX + q.x - start.x, 0), full.maxX - original.width).rounded(),
                                                 y: min(max(original.minY + q.y - start.y, 0), full.maxY - original.height).rounded(),
                                                 width: original.width, height: original.height))
        case .pullCrop(let original, .edge(let x, let y)):
            next.crop = document.crop(to: Annotation.pull(original, x, y, to: inside))
        case .pullCrop: break
        }
        if draft == nil { document.live = next }
        needsDisplay = true
    }

    /// Keeps the middle of a mark that is being moved on the picture, so it can always be picked up again.
    private func held(_ d: CGSize, _ mark: Annotation) -> CGSize {
        let b = document.renderer.bounds(of: mark), r = region
        return CGSize(width: min(max(d.width, r.minX - b.midX), r.maxX - b.midX), height: min(max(d.height, r.minY - b.midY), r.maxY - b.midY))
    }

    override func mouseUp(with event: NSEvent) {
        let live = document.live
        document.live = nil
        if let draft {
            document.add(draft)
        } else if dragged, let live {
            document.change { $0 = live }
        } else if !dragged, case .draw = gesture {
            // A click with a drawing tool picks the mark under it, or lets go of the one that is picked.
            document.selection = mark(at: convert(event.locationInWindow, from: nil))?.id
        }
        draft = nil
        gesture = nil
        pointerMoved(event)
        needsDisplay = true
    }

    private static func constrained(from a: CGPoint, to b: CGPoint, tool: MarkupTool) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        if tool == .arrow {
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4), length = hypot(dx, dy)
            return CGPoint(x: a.x + cos(angle) * length, y: a.y + sin(angle) * length)
        }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: a.x + (dx < 0 ? -side : side), y: a.y + (dy < 0 ? -side : side))
    }

    // MARK: Keyboard

    /// Single keys live here, in the canvas's own keyDown, so they only apply while the canvas has the
    /// keyboard. A text field being edited never reaches this, so every letter types.
    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty, !isEditingText else { return super.keyDown(with: event) }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 53: // Esc backs out one step at a time.
            if document.tool == .crop { document.cancelCrop() }
            else if document.selection != nil { document.selection = nil }
            else { onCancel() }
        case 51, 117: document.remove(document.selection)
        case 36, 76:
            if document.tool == .crop { document.finishCrop() }
            else if let selected = document.selected, selected.text != nil { beginText(selected) }
        case 48:
            guard document.tool != .crop else { return super.keyDown(with: event) }
            document.selectNext(shift ? -1 : 1)
            if let selected = document.selected { VoiceOver.announce("\(selected.name) selected") }
        case 123: nudge(-1, 0, shift)
        case 124: nudge(1, 0, shift)
        case 125: nudge(0, 1, shift)
        case 126: nudge(0, -1, shift)
        default:
            let key = event.charactersIgnoringModifiers?.lowercased()
            if let tool = MarkupTool.allCases.first(where: { $0.key == key }) { document.tool = tool }
            else if let size = MarkupSize.allCases.first(where: { $0.key == key }) { document.pick(size) }
            else { super.keyDown(with: event) }
        }
        needsDisplay = true
    }

    /// Moves the picked mark a point at a time, or ten with Shift.
    private func nudge(_ x: CGFloat, _ y: CGFloat, _ far: Bool) {
        guard let selected = document.selected else { return }
        let step = max(1, (1 / max(document.nativeScale, 0.1)).rounded()) * (far ? 10 : 1)
        document.update(selected.moved(by: held(CGSize(width: x * step, height: y * step), selected)), merging: "nudge \(selected.id)")
    }

    /// Edit > Copy with the canvas focused copies the edited image, the same as the toolbar's Copy.
    @objc func copy(_ sender: Any?) {
        guard !isEditingText else { return }
        onCopy()
    }

    /// While a field is open, Copy belongs to its selected text.
    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(copy(_:)) ? !isEditingText : true
    }

    // MARK: Text

    /// The live field's text sits this far right of its frame; the frame is moved back by the same
    /// amount so the first glyph lands exactly where the saved text will be drawn.
    private static let fieldTextInset: CGFloat = 2

    private func beginText(at p: CGPoint) {
        // The line is centred on the pointer, as an I-beam promises.
        let height = document.renderer.fontSize(document.activeSize) * 1.3
        let point = toImage(p)
        beginText("", at: CGPoint(x: point.x, y: max(region.minY, point.y - height / 2)), mark: nil)
    }

    private func beginText(_ mark: Annotation) {
        guard case .text(let point, let string) = mark.shape else { return }
        beginText(string, at: point, mark: mark)
    }

    private func beginText(_ string: String, at point: CGPoint, mark: Annotation?) {
        let field = NSTextField(string: string)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel("Annotation text")
        addSubview(field)
        typing = Typing(field: field, at: point, mark: mark, tool: document.tool)
        placeField()
        window?.makeFirstResponder(field)
        styleField()
        needsDisplay = true
    }

    /// Puts the field where its text will be drawn, as wide as what is in it.
    private func placeField() {
        guard let typing else { return }
        let attributes = MarkupRenderer.textAttributes(size: document.renderer.fontSize(document.activeSize) * scale, color: document.activeColor)
        let font = attributes[.font] as? NSFont ?? .systemFont(ofSize: 14)
        if typing.field.font != font || typing.field.textColor != attributes[.foregroundColor] as? NSColor {
            typing.field.font = font
            typing.field.textColor = attributes[.foregroundColor] as? NSColor
            styleField()
        }
        let width = NSAttributedString(string: typing.field.stringValue + "Mm", attributes: attributes).size().width
        let p = toView(typing.at)
        let frame = CGRect(x: p.x - Self.fieldTextInset, y: p.y, width: ceil(width) + 12, height: ceil(font.ascender - font.descender + font.leading))
        if typing.field.frame != frame { typing.field.frame = frame }
    }

    /// Typed characters get the very attributes the saved text is drawn with (Plex semibold and glow).
    private func styleField() {
        guard let editor = typing?.field.currentEditor() as? NSTextView else { return }
        let attributes = MarkupRenderer.textAttributes(size: document.renderer.fontSize(document.activeSize) * scale, color: document.activeColor)
        editor.typingAttributes = attributes
        editor.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: editor.textStorage?.length ?? 0))
        editor.insertionPointColor = document.activeColor.nsColor
    }

    func controlTextDidChange(_ obj: Notification) { placeField() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { commitText(); return true }
        if selector == #selector(NSResponder.cancelOperation(_:)) { endTyping(); return true }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitText() }

    func commitText() {
        guard let typing else { return }
        let string = typing.field.stringValue
        let color = document.activeColor, size = document.activeSize
        endTyping()
        guard let mark = typing.mark else { return document.add(Annotation(text: string, at: typing.at, color: color, size: size)) }
        // The style can have changed while it was open, so the text goes into the mark as it is now.
        guard var now = document.content.marks.first(where: { $0.id == mark.id }), string != mark.text else { return }
        now.shape = .text(at: typing.at, string)
        if now.isDegenerate { document.remove(now.id) } else { document.update(now) }
    }

    private func endTyping() {
        // Cleared first: removing the field ends its editing, which would commit it.
        let field = typing?.field
        typing = nil
        field?.removeFromSuperview()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }
}

struct MarkupCanvasView: NSViewRepresentable {
    let document: MarkupDocument
    /// What the canvas draws from. Reading it here is what makes the canvas draw again when it changes.
    let content: MarkupDocument.Content
    let selection: UUID?
    let tool: MarkupTool
    let color: MarkupColor
    let size: MarkupSize
    let onCancel: () -> Void
    let onCopy: () -> Void

    init(document: MarkupDocument, onCancel: @escaping () -> Void, onCopy: @escaping () -> Void) {
        self.document = document
        content = document.content
        selection = document.selection
        tool = document.tool
        color = document.activeColor
        size = document.activeSize
        self.onCancel = onCancel
        self.onCopy = onCopy
    }

    func makeNSView(context: Context) -> MarkupCanvas { MarkupCanvas(document: document) }

    func updateNSView(_ view: MarkupCanvas, context: Context) {
        view.onCancel = onCancel
        view.onCopy = onCopy
        view.refresh()
    }
}
