import AppKit
import SwiftUI
import UniformTypeIdentifiers
import os

/// What a card offers when dragged: a file promise (for Finder and apps that take promises),
/// the file URL (Mail, Messages, chat apps) and, for a PNG, its data (editors, web pages).
final class CaptureDragWriter: NSFilePromiseProvider {
    let url: URL
    let isImage: Bool

    init(url: URL, isImage: Bool, delegate: PromiseWriter) {
        self.url = url
        self.isImage = isImage
        super.init()
        let type = UTType(filenameExtension: url.pathExtension) ?? (isImage ? .png : .movie)
        fileType = type.identifier
        self.delegate = delegate
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        var types = super.writableTypes(for: pasteboard)
        types.append(.fileURL)
        if isImage && url.pathExtension.lowercased() == "png" { types.append(.png) }
        return types
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        if type == .png { return .promised }
        return super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        switch type {
        case .fileURL: return (url as NSURL).pasteboardPropertyList(forType: .fileURL)
        case .png: return try? Data(contentsOf: url)
        default: return super.pasteboardPropertyList(forType: type)
        }
    }
}

/// Writes a promised file by copying the capture to where it was dropped. The copy is marked
/// as Shotcard's own, so a drop into the watched folder is never taken for a new capture.
final class PromiseWriter: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    let source: URL
    private let queue = OperationQueue()
    private let log = Logger(subsystem: "info.gabrimatic.shotcard", category: "drag")

    init(source: URL) {
        self.source = source
        queue.qualityOfService = .userInitiated
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        source.lastPathComponent
    }

    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { queue }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping ((any Error)?) -> Void) {
        OwnWrites.shared.insert(url)
        do {
            if url.standardizedFileURL != source.standardizedFileURL {
                try FileManager.default.copyItem(at: source, to: url)
            }
            completionHandler(nil)
        } catch {
            log.error("promise write failed: \(error.localizedDescription, privacy: .public)")
            completionHandler(error)
        }
    }
}

/// The thumbnail's mouse handling: a click opens, a drag carries the file out.
final class DragSourceView: NSView, NSDraggingSource {
    var url: URL
    var isImage: Bool
    var image: NSImage?
    var onClick: (() -> Void)?
    /// Called with whether a drop happened, and whether it ended past the screen edge.
    var onDragEnded: ((_ dropped: Bool, _ pastEdge: Bool) -> Void)?
    var onDragStarted: (() -> Void)?
    var edgeSign: CGFloat = 1
    private var downEvent: NSEvent?
    private var writer: PromiseWriter?

    init(url: URL, isImage: Bool) {
        self.url = url
        self.isImage = isImage
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { downEvent = event }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downEvent else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard dx * dx + dy * dy > 16 else { return }
        downEvent = nil
        let writer = PromiseWriter(source: url)
        self.writer = writer
        let item = NSDraggingItem(pasteboardWriter: CaptureDragWriter(url: url, isImage: isImage, delegate: writer))
        let contents = image ?? NSWorkspace.shared.icon(forFile: url.path)
        item.setDraggingFrame(Self.fit(contents.size, in: bounds), contents: contents)
        onDragStarted?()
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    /// The image's aspect-fit rectangle, so the drag shows the picture undistorted.
    static func fit(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, rect.width > 0, rect.height > 0 else { return rect }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    override func mouseUp(with event: NSEvent) {
        if downEvent != nil { onClick?() }
        downEvent = nil
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        var pastEdge = false
        if operation == [], let screen = window?.screen {
            let frame = screen.frame
            pastEdge = edgeSign > 0 ? screenPoint.x >= frame.maxX - 4 : screenPoint.x <= frame.minX + 4
        }
        onDragEnded?(operation != [], pastEdge)
    }
}

struct DragSourceRepresentable: NSViewRepresentable {
    let url: URL
    let isImage: Bool
    let image: CGImage?
    let edgeSign: CGFloat
    let onClick: () -> Void
    let onDragStarted: () -> Void
    let onDragEnded: (Bool, Bool) -> Void

    func makeNSView(context: Context) -> DragSourceView {
        let view = DragSourceView(url: url, isImage: isImage)
        update(view)
        return view
    }

    func updateNSView(_ view: DragSourceView, context: Context) { update(view) }

    private func update(_ view: DragSourceView) {
        view.url = url
        view.isImage = isImage
        view.edgeSign = edgeSign
        view.image = image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width / 2, height: $0.height / 2)) }
        view.onClick = onClick
        view.onDragStarted = onDragStarted
        view.onDragEnded = onDragEnded
    }
}
