import AppKit
import SwiftUI

enum MarkupTool: String, CaseIterable, Identifiable, Sendable {
    case select, arrow, box, highlight, text, redact, crop

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .box: return "rectangle"
        case .highlight: return "highlighter"
        case .text: return "textformat"
        case .redact: return "eye.slash"
        case .crop: return "crop"
        }
    }

    /// Typed on the picture, without Command.
    var key: String {
        switch self {
        case .select: return "v"
        case .arrow: return "a"
        case .box: return "r"
        case .highlight: return "h"
        case .text: return "t"
        case .redact: return "b"
        case .crop: return "c"
        }
    }
}

extension MarkupSize {
    /// Typed on the picture, without Command.
    var key: String {
        switch self {
        case .small: return "1"
        case .medium: return "2"
        case .large: return "3"
        }
    }
}

/// The three brand colours, the same as everywhere else in the app.
enum MarkupColor: String, CaseIterable, Identifiable, Sendable {
    case accent, ice, ink

    var id: String { rawValue }

    var nsColor: NSColor {
        switch self {
        case .accent: return Look.accentNS
        case .ice: return Look.iceNS
        case .ink: return Look.inkNS
        }
    }

    var color: Color { Color(nsColor: nsColor) }
    var title: String {
        switch self {
        case .accent: return "Blue"
        case .ice: return "Ice"
        case .ink: return "Ink"
        }
    }
}

/// One annotation, in image pixels with the origin at the top left. It stays its own thing until the
/// picture is saved, so it can be picked up again, moved, restyled and removed.
struct Annotation: Identifiable, Equatable, Sendable {
    enum Shape: Equatable, Sendable {
        case arrow(from: CGPoint, to: CGPoint)
        case box(CGRect)
        case highlight(CGRect)
        case text(at: CGPoint, String)
        case redact(CGRect)
    }

    /// A spot that reshapes the annotation: an end of an arrow, or a side or corner of a rectangle.
    enum Handle: Hashable, Sendable {
        case from, to
        /// -1, 0 or 1 on each axis: which edges move.
        case edge(Int, Int)
    }

    var id = UUID()
    var shape: Shape
    var color: MarkupColor
    var size: MarkupSize

    init(tool: MarkupTool, from a: CGPoint, to b: CGPoint, color: MarkupColor, size: MarkupSize) {
        self.color = color
        self.size = size
        let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        switch tool {
        case .box: shape = .box(rect)
        case .highlight: shape = .highlight(rect)
        // On whole pixels, so an edge never lets half a pixel of what it covers through.
        case .redact: shape = .redact(rect.integral)
        default: shape = .arrow(from: a, to: b)
        }
    }

    init(text: String, at point: CGPoint, color: MarkupColor, size: MarkupSize) {
        shape = .text(at: point, text)
        self.color = color
        self.size = size
    }

    var name: String {
        switch shape {
        case .arrow: return "Arrow"
        case .box: return "Box"
        case .highlight: return "Highlight"
        case .text(_, let string): return "Text “\(string)”"
        case .redact: return "Redaction"
        }
    }

    var usesColor: Bool { if case .redact = shape { false } else { true } }
    var usesSize: Bool {
        switch shape {
        case .arrow, .box, .text: return true
        case .highlight, .redact: return false
        }
    }

    var text: String? { if case .text(_, let string) = shape { string } else { nil } }

    /// Too small to be meant: a click without a drag.
    var isDegenerate: Bool {
        switch shape {
        case .arrow(let a, let b): return hypot(b.x - a.x, b.y - a.y) < 6
        case .box(let r), .highlight(let r), .redact(let r): return r.width < 4 || r.height < 4
        case .text(_, let s): return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var rect: CGRect? {
        switch shape {
        case .box(let r), .highlight(let r), .redact(let r): return r
        case .arrow, .text: return nil
        }
    }

    var handles: [(handle: Handle, point: CGPoint)] {
        switch shape {
        case .arrow(let a, let b): return [(.from, a), (.to, b)]
        case .text: return []
        case .box(let r), .highlight(let r), .redact(let r): return Self.handles(of: r)
        }
    }

    static func handles(of r: CGRect) -> [(handle: Handle, point: CGPoint)] {
        let xs = [r.minX, r.midX, r.maxX], ys = [r.minY, r.midY, r.maxY]
        var all: [(handle: Handle, point: CGPoint)] = []
        for y in 0..<3 {
            for x in 0..<3 where x != 1 || y != 1 { all.append((.edge(x - 1, y - 1), CGPoint(x: xs[x], y: ys[y]))) }
        }
        return all
    }

    func moved(by d: CGSize) -> Annotation {
        func shift(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + d.width, y: p.y + d.height) }
        var copy = self
        switch shape {
        case .arrow(let a, let b): copy.shape = .arrow(from: shift(a), to: shift(b))
        case .box(let r): copy.shape = .box(r.offsetBy(dx: d.width, dy: d.height))
        case .highlight(let r): copy.shape = .highlight(r.offsetBy(dx: d.width, dy: d.height))
        case .text(let p, let string): copy.shape = .text(at: shift(p), string)
        case .redact(let r): copy.shape = .redact(r.offsetBy(dx: d.width.rounded(), dy: d.height.rounded()))
        }
        return copy
    }

    func pulled(_ handle: Handle, to p: CGPoint) -> Annotation {
        var copy = self
        switch (shape, handle) {
        case (.arrow(_, let b), .from): copy.shape = .arrow(from: p, to: b)
        case (.arrow(let a, _), .to): copy.shape = .arrow(from: a, to: p)
        case (.box(let r), .edge(let x, let y)): copy.shape = .box(Self.pull(r, x, y, to: p))
        case (.highlight(let r), .edge(let x, let y)): copy.shape = .highlight(Self.pull(r, x, y, to: p))
        case (.redact(let r), .edge(let x, let y)): copy.shape = .redact(Self.pull(r, x, y, to: p).integral)
        default: break
        }
        return copy
    }

    /// Moves the edges a handle holds to a point. Pulled past the other side, the rectangle turns over.
    static func pull(_ r: CGRect, _ x: Int, _ y: Int, to p: CGPoint) -> CGRect {
        let across = x == 0 ? (r.minX, r.maxX) : x < 0 ? (p.x, r.maxX) : (r.minX, p.x)
        let down = y == 0 ? (r.minY, r.maxY) : y < 0 ? (p.y, r.maxY) : (r.minY, p.y)
        return CGRect(x: min(across.0, across.1), y: min(down.0, down.1), width: abs(across.1 - across.0), height: abs(down.1 - down.0))
    }
}

/// What the editor holds: the marks over the picture and the part of the picture that is kept. Every change
/// goes through `change`, so each one can be undone.
@MainActor @Observable
final class MarkupDocument {
    struct Content: Equatable, Sendable {
        var marks: [Annotation] = []
        /// In image pixels. Nil for the whole picture.
        var crop: CGRect?

        /// Whether something of the capture is meant to be gone from the saved picture.
        var hidesParts: Bool {
            crop != nil || marks.contains { if case .redact = $0.shape { true } else { false } }
        }
    }

    let url: URL
    let renderer: MarkupRenderer
    /// View points per image pixel at the capture's own size (0.5 for a Retina screenshot).
    let nativeScale: CGFloat

    private(set) var content = Content() { didSet { onEdit?(isEdited) } }
    /// What a drag in progress makes of the content. The canvas shows it until the button is let go.
    var live: Content?
    var tool = MarkupTool.arrow {
        didSet {
            guard tool != oldValue else { return }
            if tool == .crop { selection = nil; beforeCrop = (oldValue, content) }
        }
    }
    var selection: UUID?
    /// True while a text is being typed, so the toolbar's Undo and Redo stay available for the typing.
    var editingText = false { didSet { if editingText != oldValue { typing.removeAllActions() } } }
    var status: String?
    /// The picture is being drawn and written: what to call that, or nil.
    var busy: String?
    /// Told whether there is anything to save.
    @ObservationIgnored var onEdit: ((Bool) -> Void)?

    private var color = AppSettings.shared.markupColor
    private var size = AppSettings.shared.markupSize
    private var past: [Content] = []
    private var future: [Content] = []
    /// What Edit > Undo and Redo reach: the typing while a text is open, and the marks otherwise.
    var undoManager: UndoManager { editingText ? typing : steps }
    @ObservationIgnored private lazy var steps: UndoManager = Steps(self)
    @ObservationIgnored private let typing = UndoManager()

    /// The marks' own steps, behind the undo manager every Mac window asks.
    private final class Steps: UndoManager {
        private weak var document: MarkupDocument?
        init(_ document: MarkupDocument) { self.document = document }
        override var canUndo: Bool { document?.canUndo ?? false }
        override var canRedo: Bool { document?.canRedo ?? false }
        override func undo() { document?.undo() }
        override func redo() { document?.redo() }
    }
    @ObservationIgnored private var lastMerge: (key: String, time: Date)?
    /// The tool and the content from before the crop tool was picked, for Esc.
    @ObservationIgnored private var beforeCrop: (tool: MarkupTool, content: Content)?

    init(url: URL, renderer: MarkupRenderer, pointSize: CGSize) {
        self.url = url
        self.renderer = renderer
        nativeScale = renderer.pixelSize.width > 0 ? pointSize.width / renderer.pixelSize.width : 1
    }

    var isEdited: Bool { content != Content() }
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var full: CGRect { CGRect(origin: .zero, size: renderer.pixelSize) }
    var selected: Annotation? { content.marks.first { $0.id == selection } }
    /// The toolbar shows the style of the mark that is picked, and the next one's otherwise.
    var activeColor: MarkupColor { selected?.color ?? color }
    var activeSize: MarkupSize { selected?.size ?? size }

    /// Changes in quick succession under one key count as one step.
    func change(merging key: String? = nil, _ edit: (inout Content) -> Void) {
        var next = content
        edit(&next)
        guard next != content else { return }
        let joins = key != nil && lastMerge?.key == key && Date.now.timeIntervalSince(lastMerge?.time ?? .distantPast) < 1
        if !joins { past.append(content) }
        lastMerge = key.map { ($0, .now) }
        future.removeAll()
        content = next
    }

    func add(_ mark: Annotation) {
        guard !mark.isDegenerate else { return }
        change { $0.marks.append(mark) }
        selection = mark.id
    }

    func update(_ mark: Annotation, merging key: String? = nil) {
        change(merging: key) { content in
            guard let index = content.marks.firstIndex(where: { $0.id == mark.id }) else { return }
            content.marks[index] = mark
        }
    }

    func remove(_ id: UUID?) {
        guard let id else { return }
        change { $0.marks.removeAll { $0.id == id } }
        if selection == id { selection = nil }
    }

    func undo() { step(from: \.past, to: \.future) }
    func redo() { step(from: \.future, to: \.past) }

    private func step(from: ReferenceWritableKeyPath<MarkupDocument, [Content]>, to: ReferenceWritableKeyPath<MarkupDocument, [Content]>) {
        guard let next = self[keyPath: from].popLast() else { return }
        self[keyPath: to].append(content)
        content = next
        lastMerge = nil
        if selected == nil { selection = nil }
    }

    func pick(_ new: MarkupColor) {
        color = new
        AppSettings.shared.markupColor = new
        if var mark = selected, mark.usesColor { mark.color = new; update(mark) }
    }

    func pick(_ new: MarkupSize) {
        size = new
        AppSettings.shared.markupSize = new
        if var mark = selected, mark.usesSize { mark.size = new; update(mark) }
    }

    /// Picks the next mark, in the order they were drawn, for the keyboard.
    func selectNext(_ step: Int) {
        let marks = content.marks
        guard !marks.isEmpty else { return }
        guard let index = marks.firstIndex(where: { $0.id == selection }) else {
            selection = (step > 0 ? marks.first : marks.last)?.id
            return
        }
        selection = marks[(index + step + marks.count) % marks.count].id
    }

    // MARK: Crop

    static let smallestCrop: CGFloat = 16

    /// A crop on whole pixels inside the picture. The whole picture counts as no crop.
    func crop(to rect: CGRect) -> CGRect? {
        var r = rect.integral.intersection(full)
        guard !r.isNull else { return nil }
        r.size.width = min(max(r.width, Self.smallestCrop), full.width)
        r.size.height = min(max(r.height, Self.smallestCrop), full.height)
        r.origin.x = min(r.minX, full.maxX - r.width)
        r.origin.y = min(r.minY, full.maxY - r.height)
        return r == full ? nil : r
    }

    func finishCrop() { tool = beforeCrop?.tool ?? .arrow }

    /// Back to the crop there was when the tool was picked.
    func cancelCrop() {
        if let before = beforeCrop { change { $0.crop = before.content.crop } }
        finishCrop()
    }
}
