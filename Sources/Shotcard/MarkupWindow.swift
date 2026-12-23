import AppKit
import SwiftUI

struct MarkupEditorView: View {
    let document: MarkupDocument
    let actions: Actions

    @MainActor
    struct Actions {
        var cancel: () -> Void
        var copy: () -> Void
        var save: () -> Void
        var openInPreview: () -> Void
        var showInFinder: () -> Void
    }

    /// Sends an editing action to the key window's responder chain, as the Edit menu does.
    private static func send(_ action: String) {
        guard let window = NSApp.keyWindow else { return }
        let selector = Selector((action))
        _ = (window.firstResponder ?? window).tryToPerform(selector, with: nil)
    }

    var body: some View {
        MarkupCanvasView(document: document, onCancel: actions.cancel, onCopy: actions.copy)
            .background(Look.ground)
            .overlay(alignment: .bottom) { MarkupNotes(document: document).padding(.bottom, 16) }
            .toolbar {
                // No Cancel button: the window's own close button and Esc (handled by the canvas, so it
                // backs out of a text, a crop or a selection first) leave without saving.
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 2) {
                        ForEach(MarkupTool.allCases) { tool in
                            StyleButton(label: "\(tool.title) (\(tool.key.uppercased()))", selected: document.tool == tool) { document.tool = tool } content: {
                                Image(systemName: tool.symbol).font(.system(size: 14, weight: .medium))
                            }
                        }
                    }
                    .padding(.horizontal, 3)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Tools")
                }
                ToolbarSpacer(.fixed, placement: .principal)
                // The three colours sit in the toolbar, one click each, drawn in their own colour (a menu
                // shows its symbols in one colour, so three dots there look the same).
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 2) {
                        ForEach(MarkupColor.allCases) { color in
                            ColorSwatch(color: color, selected: document.activeColor == color) { document.pick(color) }
                        }
                        Rectangle().fill(Look.divider).frame(width: 1, height: 16).padding(.horizontal, 3)
                        ForEach(MarkupSize.allCases) { size in
                            StyleButton(label: "\(size.title) (\(size.key))", width: 26, selected: document.activeSize == size) { document.pick(size) } content: {
                                Capsule().frame(width: 13, height: 1.5 + 2 * size.factor)
                            }
                        }
                    }
                    .padding(.horizontal, 3)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Color and size")
                }
                ToolbarSpacer(.fixed, placement: .principal)
                ToolbarItemGroup(placement: .principal) {
                    // Cmd-Z and Shift-Cmd-Z belong to Edit > Undo and Redo, which reach a text field's own
                    // undo while typing and the canvas otherwise. These buttons send the same actions
                    // down the responder chain, so a button and the shortcut always do the same thing.
                    Button("Undo", systemImage: "arrow.uturn.backward") { Self.send("undo:") }
                        .help("Undo (⌘Z)")
                        .disabled(!document.canUndo && !document.editingText)
                    Button("Redo", systemImage: "arrow.uturn.forward") { Self.send("redo:") }
                        .help("Redo (⇧⌘Z)")
                        .disabled(!document.canRedo && !document.editingText)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Button("Open in Preview", systemImage: "eye", action: actions.openInPreview)
                        Button("Show in Finder", systemImage: "folder", action: actions.showInFinder)
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                    .menuIndicator(.hidden)
                    .help("More")
                    // No shortcut here: ⌘C is Edit > Copy, which the canvas turns into this same action
                    // (and which stays the field's own copy while a text mark is being typed).
                    Button("Copy", systemImage: "doc.on.doc", action: actions.copy)
                        .help("Copy the edited picture (⌘C)")
                    Button("Save", action: actions.save)
                        .keyboardShortcut("s", modifiers: .command)
                        .buttonStyle(.glassProminent)
                        .tint(Look.accent)
                        .help("Save over the original and copy it (⌘S)")
                }
            }
            .disabled(document.busy != nil)
    }
}

/// What the editor has to say at the bottom of the canvas: the crop's size with its two buttons, a
/// confirmation, or that it is working.
private struct MarkupNotes: View {
    let document: MarkupDocument

    var body: some View {
        ZStack {
            if let busy = document.busy {
                note { ProgressView().controlSize(.small); Text(busy) }
            } else if let status = document.status {
                note { Text(status) }
            } else if document.tool == .crop {
                let crop = (document.live ?? document.content).crop
                let size = crop?.size ?? document.renderer.pixelSize
                note {
                    Text(verbatim: "\(Int(size.width)) × \(Int(size.height))").monospacedDigit()
                    PillButton(title: "Whole Picture") { document.change { $0.crop = nil } }.disabled(crop == nil)
                    PillButton(title: "Done", prominent: true) { document.finishCrop() }.help("Done (Return)")
                }
            }
        }
        .animation(Look.settle, value: document.status)
        .animation(Look.settle, value: document.busy)
        .animation(Look.settle, value: document.tool == .crop)
    }

    private func note(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 10, content: content)
            .font(Look.font(13, .medium))
            .foregroundStyle(Look.text)
            .padding(.horizontal, 10)
            .frame(minWidth: 80, minHeight: 40)
            .background(Capsule().fill(Look.ground))
            .overlay(Capsule().strokeBorder(Look.hairline, lineWidth: 1))
            .shadow(color: Look.ink.opacity(0.25), radius: 12, y: 4)
            .transition(.opacity.combined(with: .scale(scale: Look.reduceMotion ? 1 : 0.94)))
    }
}

/// A choice in the editor's toolbar: accent when it is the one in use, a faint fill under the pointer.
private struct StyleButton<Content: View>: View {
    let label: String
    var width: CGFloat = 32
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content
                .foregroundStyle(selected ? Look.onAccent : Look.text)
                .frame(width: width, height: 26)
                .background(Capsule().fill(selected ? Look.accent : hovering ? Look.fill : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.12), value: selected)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One of the three markup colours in the editor's toolbar: a dot in that colour, ringed when it is the one in use.
private struct ColorSwatch: View {
    let color: MarkupColor
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color.color)
                .frame(width: 14, height: 14)
                // A hairline, so ink shows on the dark toolbar and ice on the light one.
                .overlay(Circle().strokeBorder(Look.text.opacity(0.4), lineWidth: 0.75))
                .padding(4)
                .overlay(Circle().strokeBorder(selected ? Look.accent : Look.text.opacity(hovering ? 0.35 : 0), lineWidth: selected ? 2 : 1.5))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.12), value: selected)
        .help(color.title)
        .accessibilityLabel(color.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

@MainActor
final class MarkupWindowController: NSObject, NSWindowDelegate {
    private static var open: [MarkupWindowController] = []
    private static var opening: Set<URL> = []
    /// Wide enough that Copy and Save stay in the toolbar instead of its overflow menu.
    private static let minimum = NSSize(width: 900, height: 440)
    private let document: MarkupDocument
    private let window: NSWindow
    private let log = AppFacts.log("markup")

    /// Opens the editor for an image file, or brings its open one forward. False when it cannot be read.
    static func open(url: URL) async -> Bool {
        if let existing = open.first(where: { $0.document.url == url }) {
            AppWindows.shared.present(existing.window)
            return true
        }
        guard opening.insert(url).inserted else { return true }
        defer { opening.remove(url) }
        let loaded = await Task.detached(priority: .userInitiated) { () -> (MarkupRenderer, CGSize)? in
            guard let image = CaptureLoader.fullImage(url) else { return nil }
            return (MarkupRenderer(image: image), CaptureLoader.pointSize(url) ?? CGSize(width: image.width, height: image.height))
        }.value
        guard let (renderer, points) = loaded else { return false }
        let controller = MarkupWindowController(document: MarkupDocument(url: url, renderer: renderer, pointSize: points))
        open.append(controller)
        controller.show(points)
        return true
    }

    /// Quitting would lose markup nobody has saved. True when there is none, or the user lets it go.
    static func mayQuit() -> Bool {
        guard let unsaved = open.first(where: { $0.document.isEdited }) else { return true }
        AppWindows.shared.present(unsaved.window)
        let alert = NSAlert()
        alert.messageText = "Quit without saving your markup?"
        alert.informativeText = "The markup on “\(unsaved.window.title)” is not saved. The screenshot itself stays as it was."
        alert.addButton(withTitle: "Quit Without Saving").hasDestructiveAction = true
        alert.addButton(withTitle: "Keep Editing").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    private init(document: MarkupDocument) {
        self.document = document
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: true)
        super.init()
        let view = MarkupEditorView(document: document, actions: .init(
            cancel: { [weak self] in self?.leave() },
            copy: { [weak self] in self?.copy() },
            save: { [weak self] in self?.save() },
            openInPreview: { [weak self] in self?.leave { Self.openInPreview(document.url) } },
            showInFinder: { NSWorkspace.shared.activateFileViewerSelecting([document.url]) }))
        let hosting = NSHostingController(rootView: view)
        hosting.sceneBridgingOptions = [.toolbars]
        window.contentViewController = hosting
        window.title = document.url.deletingPathExtension().lastPathComponent
        // The name is in the Window menu and in Mission Control. In the title bar it would push Copy and Save
        // out of the toolbar.
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Look.groundNS
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.representedURL = document.url
        window.minSize = Self.minimum
        document.onEdit = { [weak window] in window?.isDocumentEdited = $0 }
    }

    private func show(_ points: CGSize) {
        // On the display under the pointer, which is where the card was clicked.
        let visible = (CardStackController.screenUnderPointer() ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let maxW = visible.width * 0.8, maxH = visible.height * 0.84 - 52
        let s = min(1, maxW / max(points.width + 40, 1), maxH / max(points.height + 40, 1))
        let w = min(visible.width, max(Self.minimum.width, (points.width + 40) * s)), h = min(visible.height, max(Self.minimum.height, (points.height + 40) * s + 52))
        // A second editor steps down and to the right of the first, so neither hides the other's title.
        let step = CGFloat((Self.open.count - 1) % 6) * 26
        window.setFrame(CGRect(x: min(visible.midX - w / 2 + step, visible.maxX - w), y: max(visible.midY - h / 2 - step, visible.minY), width: w, height: h).integral, display: false)
        AppWindows.shared.present(window)
        // The canvas takes the keyboard, so the tool keys and Esc work straight away.
        if let canvas { window.makeFirstResponder(canvas) }
    }

    private var canvas: MarkupCanvas? { window.contentView?.firstSubview(of: MarkupCanvas.self) }

    /// Runs the drawing and the encoding off the main thread, with the toolbar at rest until it is done.
    private func work<T: Sendable>(_ name: String, _ job: @escaping @Sendable (MarkupRenderer, MarkupDocument.Content, URL, CGSize) throws -> T, then: @escaping (Result<T, Error>) -> Void) {
        guard document.busy == nil else { return }
        canvas?.commitText()
        document.busy = name
        let renderer = document.renderer, content = document.content, url = document.url
        let kept = content.crop?.size ?? renderer.pixelSize
        let points = CGSize(width: kept.width * document.nativeScale, height: kept.height * document.nativeScale)
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try job(renderer, content, url, points) } }.value
            document.busy = nil
            then(result)
        }
    }

    private func copy() {
        work("Copying…") { renderer, content, _, points in
            guard let image = renderer.render(content), let png = Clipboard.pngData(of: image, pointSize: points) else { throw ImageSaver.SaveError.undrawable }
            return png
        } then: { [weak self] result in
            guard let self else { return }
            if case .success(let png) = result, Clipboard.copy(png: png) { self.flash("Copied") } else { self.flash("Couldn’t copy") }
        }
    }

    private func save() {
        work("Saving…") { renderer, content, url, _ in
            if content != MarkupDocument.Content() {
                guard let image = renderer.render(content) else { throw ImageSaver.SaveError.undrawable }
                try ImageSaver.save(image, over: url, hidesParts: content.hidesParts)
            }
            guard let payload = Clipboard.payload(for: url, kind: .image) else { throw ImageSaver.SaveError.unreadable }
            return payload
        } then: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let payload):
                Clipboard.copy(payload)
                self.log.info("saved markup on \(self.document.url.lastPathComponent, privacy: .private)")
                self.close()
            case .failure(let error):
                let alert = NSAlert()
                alert.messageText = "Couldn’t save the screenshot"
                alert.informativeText = error.localizedDescription
                alert.beginSheetModal(for: self.window)
            }
        }
    }

    /// Leaves without saving, and asks first when that loses something.
    private func leave(then: (() -> Void)? = nil) {
        guard document.busy == nil, window.attachedSheet == nil else { return }
        canvas?.commitText()
        guard document.isEdited else { close(); then?(); return }
        let alert = NSAlert()
        alert.messageText = "Discard your markup?"
        alert.informativeText = "The screenshot stays as it was."
        alert.addButton(withTitle: "Discard").hasDestructiveAction = true
        alert.addButton(withTitle: "Keep Editing").keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .alertFirstButtonReturn else { return }
                self?.close()
                then?()
            }
        }
    }

    private static func openInPreview(_ url: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Preview.app"), configuration: configuration)
    }

    private func flash(_ text: String) {
        document.status = text
        VoiceOver.announce(text)
        Task { [weak document] in
            try? await Task.sleep(for: .seconds(1.4))
            if document?.status == text { document?.status = nil }
        }
    }

    private func close() {
        window.delegate = nil
        window.close()
        AppWindows.release(window)
        Self.open.removeAll { $0 === self }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { document.undoManager }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        leave()
        return false
    }

    /// Holds a drag on the window's edge at the minimum size, so Copy and Save never leave the toolbar.
    /// The window's own `minSize` is not enough: the hosted SwiftUI view sets it again from its content.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: max(frameSize.width, Self.minimum.width), height: max(frameSize.height, Self.minimum.height))
    }
}

private extension NSView {
    func firstSubview<T: NSView>(of type: T.Type) -> T? {
        for sub in subviews {
            if let match = sub as? T { return match }
            if let match = sub.firstSubview(of: type) { return match }
        }
        return nil
    }
}
