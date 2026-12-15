import AppKit
import CoreImage
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import os

enum MarkupTool: String, CaseIterable, Identifiable, Sendable {
    case arrow, box, highlight, text, redact

    var id: String { rawValue }

    var title: String {
        switch self {
        case .arrow: return "Arrow"
        case .box: return "Box"
        case .highlight: return "Highlight"
        case .text: return "Text"
        case .redact: return "Redact"
        }
    }

    var symbol: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .box: return "rectangle"
        case .highlight: return "highlighter"
        case .text: return "textformat"
        case .redact: return "eye.slash"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .arrow: return "a"
        case .box: return "r"
        case .highlight: return "h"
        case .text: return "t"
        case .redact: return "b"
        }
    }
}

/// The three brand colours, the same as everywhere else in the app.
enum MarkupColor: String, CaseIterable, Identifiable, Sendable {
    case accent, ice, ink

    var id: String { rawValue }

    var nsColor: NSColor {
        switch self {
        case .accent: return Brand.accentNS
        case .ice: return Brand.iceNS
        case .ink: return Brand.inkNS
        }
    }

    var cgColor: CGColor { nsColor.cgColor }
    var color: Color { Color(nsColor: nsColor) }
    var title: String { rawValue.capitalized }
}

/// One annotation, in image pixels with the origin at the top left.
struct Mark: Equatable, Sendable {
    enum Shape: Equatable, Sendable {
        case arrow(from: CGPoint, to: CGPoint)
        case box(CGRect)
        case highlight(CGRect)
        case text(at: CGPoint, String)
        case redact(CGRect)
    }

    var shape: Shape
    var color: MarkupColor

    /// Too small to be meant: a click without a drag.
    var isDegenerate: Bool {
        switch shape {
        case .arrow(let a, let b): return hypot(b.x - a.x, b.y - a.y) < 6
        case .box(let r), .highlight(let r), .redact(let r): return r.width < 4 || r.height < 4
        case .text(_, let s): return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    static func shape(for tool: MarkupTool, from a: CGPoint, to b: CGPoint) -> Shape {
        let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        switch tool {
        case .arrow: return .arrow(from: a, to: b)
        case .box: return .box(rect)
        case .highlight: return .highlight(rect)
        case .redact: return .redact(rect)
        case .text: return .text(at: a, "")
        }
    }
}

/// Draws an image and its marks. The same code renders the editor's canvas and the saved file,
/// so what you see is exactly what is written.
struct MarkupRenderer {
    let image: CGImage

    init(image: CGImage) {
        self.image = image
    }

    var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }
    var lineWidth: CGFloat { max(4, CGFloat(max(image.width, image.height)) / 220) }
    var fontSize: CGFloat { max(24, CGFloat(max(image.width, image.height)) / 36) }

    /// Draws into a context whose user space is image pixels, origin top left (flipped).
    func draw(_ marks: [Mark], in ctx: CGContext, includeImage: Bool = true) {
        let full = CGRect(origin: .zero, size: pixelSize)
        if includeImage { drawImage(image, in: full, ctx: ctx) }
        for mark in marks { draw(mark, in: ctx) }
    }

    private func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        // The context is flipped; CGImage draws bottom-up, so flip it back for the image.
        ctx.translateBy(x: 0, y: rect.maxY + rect.minY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: rect)
        ctx.restoreGState()
    }

    func draw(_ mark: Mark, in ctx: CGContext) {
        let color = mark.color.cgColor
        ctx.saveGState()
        defer { ctx.restoreGState() }
        switch mark.shape {
        case .arrow(let a, let b):
            let path = Self.arrowPath(from: a, to: b, width: lineWidth)
            ctx.setShadow(offset: .zero, blur: lineWidth * 1.2, color: Brand.inkNS.withAlphaComponent(0.35).cgColor)
            ctx.addPath(path)
            ctx.setFillColor(color)
            ctx.fillPath()
        case .box(let r):
            ctx.setShadow(offset: .zero, blur: lineWidth, color: Brand.inkNS.withAlphaComponent(0.3).cgColor)
            let radius = min(lineWidth * 2.5, min(r.width, r.height) / 2)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setStrokeColor(color)
            ctx.setLineWidth(lineWidth)
            ctx.strokePath()
        case .highlight(let r):
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(color.copy(alpha: 0.4) ?? color)
            let radius = min(lineWidth, r.height / 4)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
        case .redact(let r):
            // An opaque fill: nothing of the pixels underneath is kept, so nothing can be recovered
            // from the saved file. (Pixelation and blur leave a pattern that can be partly reversed.)
            ctx.setFillColor(Brand.inkNS.cgColor)
            ctx.fill(r)
        case .text(let p, let string):
            let nsctx = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsctx
            let attributed = Self.attributed(string, size: fontSize, color: mark.color)
            attributed.draw(at: p)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// The one text style: IBM Plex Sans semibold with a contrasting glow. The editor's live field
    /// uses these same attributes, so text looks the same while typing and once it is drawn.
    static func textAttributes(size: CGFloat, color: MarkupColor) -> [NSAttributedString.Key: Any] {
        let font = Brand.nsFont(size, .semibold)
        // The glow is the other end of the palette: ice round ink and accent text, ink round ice text.
        let outline: NSColor = color == .ice ? Brand.inkNS : Brand.iceNS
        let shadow = NSShadow()
        shadow.shadowColor = outline.withAlphaComponent(0.9)
        shadow.shadowBlurRadius = size * 0.12
        shadow.shadowOffset = .zero
        return [.font: font, .foregroundColor: color.nsColor, .shadow: shadow]
    }

    static func attributed(_ string: String, size: CGFloat, color: MarkupColor) -> NSAttributedString {
        NSAttributedString(string: string, attributes: textAttributes(size: size, color: color))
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

    /// The image with all marks, at full resolution.
    func render(_ marks: [Mark]) -> CGImage? {
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let finalSpace = space.model == .rgb ? space : (CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB())
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: finalSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(image.height))
        ctx.scaleBy(x: 1, y: -1)
        draw(marks, in: ctx)
        return ctx.makeImage()
    }
}

/// Writes an edited image over the original, keeping its format, DPI and extended attributes
/// (the system's screen-capture marker), so it still behaves like the capture it was.
enum ImageSaver {
    enum SaveError: LocalizedError {
        case unreadable, unwritable(String)
        var errorDescription: String? {
            switch self {
            case .unreadable: return "The original file could not be read. It may have been moved or deleted."
            case .unwritable(let reason): return "The image could not be saved. \(reason)"
            }
        }
    }

    static func save(_ image: CGImage, over url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source) else {
            throw SaveError.unreadable
        }
        var props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        props[kCGImagePropertyOrientation] = 1
        props.removeValue(forKey: kCGImagePropertyPixelWidth)
        props.removeValue(forKey: kCGImagePropertyPixelHeight)
        let folder = url.deletingLastPathComponent()
        let temp = folder.appendingPathComponent(".\(url.lastPathComponent).shotcard-\(UUID().uuidString.prefix(8))")
        OwnWrites.shared.insert(url)
        OwnWrites.shared.insert(temp)
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, type, 1, nil) else {
            throw SaveError.unwritable("The folder is not writable.")
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: temp)
            throw SaveError.unwritable("Encoding failed.")
        }
        copyXattrs(from: url, to: temp)
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw SaveError.unwritable(error.localizedDescription)
        }
    }

    /// Copies every extended attribute except the quarantine flag.
    static func copyXattrs(from src: URL, to dst: URL) {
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

// MARK: - Editor model

@MainActor @Observable
final class MarkupDocument {
    let url: URL
    let renderer: MarkupRenderer
    var marks: [Mark] = []
    var redo: [Mark] = []
    var tool: MarkupTool = .arrow
    var color: MarkupColor = .accent
    var status: String?
    /// True while a text mark is being typed, so the toolbar's Undo and Redo stay available for the typing.
    var editingText = false
    /// The mark being drawn right now.
    var draft: Mark?

    /// View points per image pixel at the capture's own size (0.5 for a Retina screenshot).
    let nativeScale: CGFloat

    init(url: URL, image: CGImage) {
        self.url = url
        renderer = MarkupRenderer(image: image)
        let points = CaptureLoader.pointSize(url)?.width ?? CGFloat(image.width)
        nativeScale = image.width > 0 ? points / CGFloat(image.width) : 1
    }

    func add(_ mark: Mark) {
        guard !mark.isDegenerate else { return }
        marks.append(mark)
        redo.removeAll()
    }

    func undo() {
        guard let last = marks.popLast() else { return }
        redo.append(last)
    }

    func redoLast() {
        guard let mark = redo.popLast() else { return }
        marks.append(mark)
    }
}

// MARK: - Canvas

/// Draws the image scaled to fit and turns drags into marks.
final class MarkupCanvas: NSView, NSTextFieldDelegate, NSUserInterfaceValidations {
    let document: MarkupDocument
    /// Esc with no text field open: the editor's Cancel.
    var onCancel: () -> Void = {}
    private var start: CGPoint?
    /// Copies the edited image (Edit > Copy, Command-C). Set by the editor.
    var onCopy: () -> Void = {}
    private var editor: NSTextField? { didSet { document.editingText = editor != nil } }
    private var editorPoint: CGPoint = .zero

    init(document: MarkupDocument) {
        self.document = document
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Screenshot being annotated")
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// Over the picture the pointer says what a press will do: a crosshair to draw, an I-beam to type.
    override func resetCursorRects() {
        addCursorRect(imageRect, cursor: document.tool == .text ? .iBeam : .crosshair)
    }

    /// The canvas takes the keyboard as soon as it is in a window, so the tool keys and Esc work
    /// the moment the editor opens, without a click first.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window, window.firstResponder == nil || window.firstResponder === window { window.makeFirstResponder(self) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The image's rectangle in view coordinates.
    var imageRect: CGRect {
        let size = document.renderer.pixelSize
        guard size.width > 0, size.height > 0 else { return bounds }
        let pad: CGFloat = 20
        let area = bounds.insetBy(dx: pad, dy: pad)
        let scale = min(area.width / size.width, area.height / size.height, document.nativeScale)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h).integral
    }

    private var scale: CGFloat { imageRect.width / max(document.renderer.pixelSize.width, 1) }

    func toImage(_ p: CGPoint) -> CGPoint {
        let r = imageRect
        let x = min(max(p.x, r.minX), r.maxX), y = min(max(p.y, r.minY), r.maxY)
        return CGPoint(x: (x - r.minX) / scale, y: (y - r.minY) / scale)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = imageRect
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 24, color: Brand.inkNS.withAlphaComponent(0.28).cgColor)
        ctx.setFillColor(Brand.groundNS.cgColor)
        ctx.fill(r)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: scale, y: scale)
        var marks = document.marks
        if let draft = document.draft { marks.append(draft) }
        document.renderer.draw(marks, in: ctx)
        ctx.restoreGState()
    }

    // MARK: Keyboard

    /// Single-key tool shortcuts live here, in the canvas's own keyDown, so they only apply while
    /// the canvas has the keyboard. A text field being edited never reaches this, so every letter types.
    override func keyDown(with event: NSEvent) {
        let blocked: NSEvent.ModifierFlags = [.command, .control, .option]
        if event.modifierFlags.intersection(blocked).isEmpty, !isEditingText,
           let key = event.charactersIgnoringModifiers?.lowercased(),
           let tool = MarkupTool.allCases.first(where: { String($0.shortcut.character) == key }) {
            document.tool = tool
            return
        }
        if event.keyCode == 53, !isEditingText { onCancel(); return }
        super.keyDown(with: event)
    }

    /// Edit > Undo and Redo land here because the text field is a subview of the canvas. While a
    /// field is being edited they belong to its typing, which the window's undo manager holds;
    /// otherwise they step through the marks.
    private var fieldUndoManager: UndoManager? { window?.firstResponder?.undoManager }

    @objc func undo(_ sender: Any?) {
        if isEditingText { fieldUndoManager?.undo() } else { document.undo() }
        needsDisplay = true
    }

    /// Edit > Copy with the canvas focused copies the edited image, the same as the toolbar's Copy.
    @objc func copy(_ sender: Any?) {
        guard !isEditingText else { return }
        onCopy()
    }

    @objc func redo(_ sender: Any?) {
        if isEditingText { fieldUndoManager?.redo() } else { document.redoLast() }
        needsDisplay = true
    }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return isEditingText ? fieldUndoManager?.canUndo ?? false : !document.marks.isEmpty
        case #selector(redo(_:)): return isEditingText ? fieldUndoManager?.canRedo ?? false : !document.redo.isEmpty
        // While a field is open, Copy belongs to its selected text.
        case #selector(NSText.copy(_:)): return !isEditingText
        default: return true
        }
    }

    override func mouseDown(with event: NSEvent) {
        commitText()
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        guard imageRect.contains(p) else { return }
        if document.tool == .text {
            beginText(at: p)
            return
        }
        start = toImage(p)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        var end = toImage(convert(event.locationInWindow, from: nil))
        // Shift keeps arrows at 45° steps and boxes square.
        if event.modifierFlags.contains(.shift) { end = Self.constrain(from: start, to: end, tool: document.tool) }
        document.draft = Mark(shape: Mark.shape(for: document.tool, from: start, to: end), color: document.color)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if let draft = document.draft { document.add(draft) }
        document.draft = nil
        start = nil
        needsDisplay = true
    }

    static func constrain(from a: CGPoint, to b: CGPoint, tool: MarkupTool) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        if tool == .arrow {
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let len = hypot(dx, dy)
            return CGPoint(x: a.x + cos(angle) * len, y: a.y + sin(angle) * len)
        }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: a.x + (dx < 0 ? -side : side), y: a.y + (dy < 0 ? -side : side))
    }

    // MARK: Text

    /// The live field's text sits this far right of its frame; the frame is moved back by the same
    /// amount so the first glyph lands exactly where the saved text will be drawn.
    static let fieldTextInset: CGFloat = 2

    private func beginText(at p: CGPoint) {
        let fontSize = document.renderer.fontSize * scale
        let attributes = MarkupRenderer.textAttributes(size: fontSize, color: document.color)
        let font = attributes[.font] as? NSFont ?? NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let field = NSTextField(frame: CGRect(x: p.x - Self.fieldTextInset, y: p.y, width: max(180, bounds.width / 3), height: lineHeight))
        field.font = font
        field.textColor = attributes[.foregroundColor] as? NSColor
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = "Text"
        field.delegate = self
        field.setAccessibilityLabel("Annotation text")
        addSubview(field)
        window?.makeFirstResponder(field)
        // Typed characters get the very attributes the saved text is drawn with (Plex semibold and glow).
        if let editor = field.currentEditor() as? NSTextView {
            editor.typingAttributes = attributes
        }
        self.editor = field
        editorPoint = toImage(p)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { commitText(); return true }
        if selector == #selector(NSResponder.cancelOperation(_:)) { cancelText(); return true }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitText() }

    func commitText() {
        guard let field = editor else { return }
        editor = nil
        let text = field.stringValue
        field.removeFromSuperview()
        document.add(Mark(shape: .text(at: editorPoint, text), color: document.color))
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    private func cancelText() {
        // Clear the reference first: removing the field ends its editing, which would commit it.
        let field = editor
        editor = nil
        field?.removeFromSuperview()
        window?.makeFirstResponder(self)
    }

    var isEditingText: Bool { editor != nil }
}

struct MarkupCanvasRepresentable: NSViewRepresentable {
    let document: MarkupDocument
    /// Changes whenever marks change, so the canvas redraws.
    let revision: Int
    /// The tool in use, so the canvas shows the right pointer for it.
    let tool: MarkupTool
    var onCancel: () -> Void = {}
    var onCopy: () -> Void = {}

    func makeNSView(context: Context) -> MarkupCanvas {
        let canvas = MarkupCanvas(document: document)
        canvas.onCancel = onCancel
        canvas.onCopy = onCopy
        return canvas
    }

    func updateNSView(_ view: MarkupCanvas, context: Context) {
        view.onCancel = onCancel
        view.onCopy = onCopy
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for: view)
    }
}

// MARK: - Window

struct MarkupEditorView: View {
    @Bindable var document: MarkupDocument
    var onCancel: () -> Void
    var onCopy: () -> Void
    var onSave: () -> Void
    var onOpenInPreview: () -> Void

    /// Sends an editing action to the key window's responder chain, as the Edit menu does.
    @MainActor
    static func send(_ action: String, in window: NSWindow? = NSApp.keyWindow) {
        guard let window else { return }
        let selector = Selector((action))
        _ = (window.firstResponder ?? window).tryToPerform(selector, with: nil) || window.tryToPerform(selector, with: nil)
    }

    var body: some View {
        MarkupCanvasRepresentable(document: document, revision: document.marks.count &* 31 &+ document.redo.count, tool: document.tool, onCancel: onCancel, onCopy: onCopy)
            .background(Brand.ground)
            .overlay(alignment: .bottom) {
                if let status = document.status {
                    Text(status)
                        .font(.plex(13, .medium))
                        .foregroundStyle(Brand.text)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .glassEffect(.regular, in: Capsule())
                        .padding(.bottom, 16)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .animation(.smooth(duration: 0.2), value: document.status)
            .toolbar {
                // No Cancel button: the window's own close button and Esc (handled by the canvas, so it
                // cancels a text field first) leave without saving.
                ToolbarItem(placement: .principal) {
                    Picker("Tool", selection: $document.tool) {
                        ForEach(MarkupTool.allCases) { tool in
                            Label(tool.title, systemImage: tool.symbol).tag(tool)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelStyle(.iconOnly)
                    .help("Arrow A, Box R, Highlight H, Text T, Redact B")
                    .accessibilityLabel("Markup tool")
                }
                // The three colours sit in the toolbar, one click each, drawn in their own colour (a menu
                // shows its symbols in one colour, so three dots there look the same).
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 0) {
                        ForEach(MarkupColor.allCases) { c in
                            ColorSwatch(color: c, selected: document.color == c) { document.color = c }
                        }
                    }
                    .padding(.horizontal, 2)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Color")
                }
                ToolbarItemGroup(placement: .principal) {
                    // Cmd-Z and Shift-Cmd-Z belong to Edit > Undo and Redo, which reach a text field's own
                    // undo while typing and the canvas otherwise. These buttons send the same actions
                    // down the responder chain, so a button and the shortcut always do the same thing.
                    Button("Undo", systemImage: "arrow.uturn.backward") { MarkupEditorView.send("undo:") }
                        .help("Undo (⌘Z)")
                        .disabled(document.marks.isEmpty && !document.editingText)
                    Button("Redo", systemImage: "arrow.uturn.forward") { MarkupEditorView.send("redo:") }
                        .help("Redo (⇧⌘Z)")
                        .disabled(document.redo.isEmpty && !document.editingText)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Button("Open in Preview", action: onOpenInPreview)
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                    .menuIndicator(.hidden)
                    // No shortcut here: ⌘C is Edit > Copy, which the canvas turns into this same action
                    // (and which stays the field's own copy while a text mark is being typed).
                    Button("Copy", systemImage: "doc.on.doc", action: onCopy)
                        .help("Copy the edited image (⌘C)")
                    Button("Save", action: onSave)
                        .keyboardShortcut("s", modifiers: .command)
                        .buttonStyle(.glassProminent)
                        .tint(Brand.accent)
                        .help("Save over the original and copy it (⌘S)")
                }
            }
    }
}

/// One of the three markup colours in the editor's toolbar: a dot in that colour, ringed when it is the one in use.
struct ColorSwatch: View {
    let color: MarkupColor
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color.color)
                .frame(width: 14, height: 14)
                // A hairline, so ink shows on the dark toolbar and ice on the light one.
                .overlay(Circle().strokeBorder(Brand.text.opacity(0.4), lineWidth: 0.75))
                .padding(4)
                .overlay(Circle().strokeBorder(Brand.text, lineWidth: selected ? 1.5 : 0))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(color.title)
        .accessibilityLabel(color.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

@MainActor
final class MarkupWindowController: NSObject, NSWindowDelegate {
    static var open: [MarkupWindowController] = []
    /// Wide enough that Copy and Save stay in the toolbar instead of its overflow menu.
    private static let minWidth: CGFloat = 840
    private static let minHeight: CGFloat = 420
    let document: MarkupDocument
    let window: NSWindow
    var onSaved: ((URL) -> Void)?
    /// Where Copy and Save put the picture.
    var pasteboard: NSPasteboard = .general
    private let log = Logger(subsystem: "info.gabrimatic.shotcard", category: "markup")

    /// Opens the editor for an image file, or returns nil when it cannot be read.
    static func open(url: URL, onSaved: ((URL) -> Void)? = nil) -> MarkupWindowController? {
        if let existing = open.first(where: { $0.document.url == url }) {
            NSApp.activate()
            existing.window.makeKeyAndOrderFront(nil)
            return existing
        }
        guard let image = CaptureLoader.fullImage(url) else { return nil }
        let controller = MarkupWindowController(document: MarkupDocument(url: url, image: image))
        controller.onSaved = onSaved
        open.append(controller)
        controller.show()
        return controller
    }

    init(document: MarkupDocument) {
        self.document = document
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: true)
        super.init()
        let view = MarkupEditorView(document: document,
                                    onCancel: { [weak self] in self?.cancel() },
                                    onCopy: { [weak self] in self?.copy() },
                                    onSave: { [weak self] in self?.save() },
                                    onOpenInPreview: { [weak self] in self?.openInPreview() })
        let hosting = NSHostingController(rootView: view)
        hosting.sceneBridgingOptions = [.toolbars, .title]
        window.contentViewController = hosting
        window.title = document.url.deletingPathExtension().lastPathComponent
        window.subtitle = "Markup"
        window.toolbarStyle = .unified
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.representedURL = document.url
        window.minSize = CGSize(width: Self.minWidth, height: Self.minHeight)
    }

    func show() {
        // On the display under the pointer, which is where the card was clicked.
        let visible = (CardStackController.screenUnderPointer() ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let points = CaptureLoader.pointSize(document.url) ?? document.renderer.pixelSize
        let maxW = visible.width * 0.8, maxH = visible.height * 0.8 - 52
        let s = min(1, maxW / max(points.width + 40, 1), maxH / max(points.height + 40, 1))
        let w = max(Self.minWidth, (points.width + 40) * s), h = max(Self.minHeight, (points.height + 40) * s + 52)
        window.setFrame(CGRect(x: visible.midX - w / 2, y: visible.midY - h / 2, width: w, height: h).integral, display: false)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // The canvas takes the keyboard, so the tool keys and Esc work straight away.
        if let canvas = window.contentView?.firstSubview(of: MarkupCanvas.self) { window.makeFirstResponder(canvas) }
    }

    private func rendered() -> CGImage? {
        (window.contentView?.firstSubview(of: MarkupCanvas.self))?.commitText()
        return document.renderer.render(document.marks)
    }

    func copy() {
        guard let image = rendered() else { flash("Could not render the image"); return }
        let size = document.renderer.pixelSize
        Clipboard.copy(image: image, pointSize: CGSize(width: size.width * document.nativeScale, height: size.height * document.nativeScale), to: pasteboard)
        flash("Copied")
    }

    func save() {
        guard let image = rendered() else { flash("Could not render the image"); return }
        do {
            if !document.marks.isEmpty { try ImageSaver.save(image, over: document.url) }
            Clipboard.copy(document.url, kind: .image, to: pasteboard)
            log.info("saved markup on \(self.document.url.lastPathComponent, privacy: .public)")
            onSaved?(document.url)
            close()
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn’t save the screenshot"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            alert.beginSheetModal(for: window)
        }
    }

    func cancel() {
        guard !document.marks.isEmpty else { close(); return }
        let alert = NSAlert()
        alert.messageText = "Discard your markup?"
        alert.informativeText = "The screenshot stays as it was."
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Keep Editing")
        alert.buttons.first?.hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { MainActor.assumeIsolated { self?.close() } }
        }
    }

    func openInPreview() {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([document.url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Preview.app"),
                                configuration: config)
        close()
    }

    private func flash(_ text: String) {
        document.status = text
        Task { [weak document] in
            try? await Task.sleep(for: .seconds(1.4))
            if document?.status == text { document?.status = nil }
        }
    }

    func close() {
        window.delegate = nil
        window.close()
        Self.open.removeAll { $0 === self }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancel()
        return false
    }

    /// Holds a drag on the window's edge at the minimum size, so Copy and Save never leave the toolbar.
    /// The window's own `minSize` is not enough: the hosted SwiftUI view sets it again from its content.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: max(frameSize.width, Self.minWidth), height: max(frameSize.height, Self.minHeight))
    }
}

extension NSView {
    func firstSubview<T: NSView>(of type: T.Type) -> T? {
        for sub in subviews {
            if let match = sub as? T { return match }
            if let match = sub.firstSubview(of: type) { return match }
        }
        return nil
    }
}
