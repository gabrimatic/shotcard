import AppKit
import SwiftUI
import VisionKit

@MainActor @Observable
final class PinModel {
    let url: URL
    let image: CGImage
    /// The picture's size in points, so a copy of it pastes at the size of the capture.
    let pointSize: CGSize
    var hovering = false
    /// The pointer is on the close button.
    var overClose = false
    var opacity: Double = 1
    /// What the pin says for a moment: its opacity after a change, or that it was copied.
    private(set) var note: String?
    @ObservationIgnored private var noteTask: Task<Void, Never>?
    var reduceTransparency = false
    /// Live Text over the picture, once VisionKit has read it.
    @ObservationIgnored var liveText: PinLiveText?

    init(url: URL, image: CGImage, pointSize: CGSize) {
        self.url = url
        self.image = image
        self.pointSize = pointSize
    }

    static let minOpacity = 0.2
    var percent: String { "\(Int((opacity * 100).rounded()))%" }

    func flash(_ text: String) {
        note = text
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { self?.note = nil }
        }
    }
}

/// A screenshot pinned above every window: framed in glass, moved by dragging anywhere,
/// resized from its edges or with a pinch, made see-through with a two-finger scroll.
final class PinPanel: NSPanel {
    /// The least a pin can be shrunk to: its long side stays at 96 points, or its short side at 24.
    let least: CGSize

    init(size: CGSize) {
        let shrink = min(1, max(96 / max(size.width, size.height), 24 / min(size.width, size.height)))
        least = CGSize(width: size.width * shrink, height: size.height * shrink)
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        // Hide Others, or a hidden launch, must not take this off the screen.
        canHide = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isMovableByWindowBackground = true
        // Joining all applications keeps a pin in place in Stage Manager while a window of Shotcard is open:
        // the app is a regular one then, and its other windows go to the strip when it steps back.
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
        minSize = least
        setAccessibilityLabel("Pinned screenshot")
    }

    override var canBecomeKey: Bool { true }

    /// A press on a pin that is not key yet would only make it key, and the drag that follows would
    /// select nothing. The pin takes the keyboard first, so the first drag over text selects it.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !isKeyWindow { makeKeyAndOrderFront(nil) }
        super.sendEvent(event)
    }
}

final class PinHostingView: NSHostingView<PinView> {
    var onScroll: ((NSEvent) -> Void)?
    var onMagnify: ((NSEvent) -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    /// The pointer over the pin, in this view's coordinates, or nil once it left.
    var onPointer: ((CGPoint?) -> Void)?
    var menuProvider: (() -> NSMenu)?
    /// Where the pin's own controls are right now (the close button while it shows), in this view's coordinates.
    var controlFrames: () -> [CGRect] = { [] }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.userInfo?["pin"] != nil { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: ["pin": true]))
    }

    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); onPointer?(convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); onPointer?(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); onPointer?(nil) }
    override func scrollWheel(with event: NSEvent) { onScroll?(event) }
    override func magnify(with event: NSEvent) { onMagnify?(event) }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    /// Command keys come this way first, before the menu bar's Close and Copy can take them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        window?.isKeyWindow == true && event.modifierFlags.contains(.command) && onKey?(event) == true || super.performKeyEquivalent(with: event)
    }

    /// A press on the picture moves the pin. The system does not start that move by itself for a hosting
    /// view in this panel: the press is delivered here, so the view starts the move. A press on a control
    /// goes to SwiftUI as usual.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if controlFrames().contains(where: { $0.insetBy(dx: -4, dy: -4).contains(point) }) {
            super.mouseDown(with: event)
        } else {
            window?.performDrag(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}

/// Live Text on a pinned screenshot: select text by dragging over it, click links, phone
/// numbers and dates, and right-click text for Copy, Look Up, Translate and Share. Drags
/// anywhere else still move the pin, because this layer only takes the pointer where VisionKit
/// has something under it.
@MainActor
final class PinLiveText: NSView, ImageAnalysisOverlayViewDelegate {
    let overlay = ImageAnalysisOverlayView()
    /// The image's pixel size, to find where it sits inside the frame.
    let imageSize: CGSize
    let inset: CGFloat
    /// Areas in the superview's coordinates that belong to controls above the picture (the
    /// close button while it shows), so a click there never starts a text selection.
    var reserved: () -> [CGRect] = { [] }
    private var task: Task<Void, Never>?
    private static let log = AppFacts.log("livetext")

    init(imageSize: CGSize, inset: CGFloat) {
        self.imageSize = imageSize
        self.inset = inset
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.delegate = self
        overlay.preferredInteractionTypes = [.textSelection, .dataDetectors]
        overlay.isSupplementaryInterfaceHidden = true
        addSubview(overlay)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    var hasText: Bool { !(overlay.analysis?.transcript.isEmpty ?? true) }
    var allText: String { overlay.analysis?.transcript ?? "" }
    var selectedText: String { overlay.hasActiveTextSelection ? overlay.selectedText : "" }

    /// Reads the picture with VisionKit in the background. Text and QR codes only.
    func analyze(_ image: CGImage) {
        guard ImageAnalyzer.isSupported else { return }
        task = Task { [weak self] in
            let analyzer = ImageAnalyzer()
            let configuration = ImageAnalyzer.Configuration([.text, .machineReadableCode])
            do {
                let analysis = try await analyzer.analyze(image, orientation: .up, configuration: configuration)
                guard !Task.isCancelled else { return }
                self?.overlay.analysis = analysis
            } catch {
                Self.log.error("live text analysis failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Done once the analysis is in.
    var isReady: Bool { overlay.analysis != nil }

    func cancel() { task?.cancel() }

    /// The picture's aspect-fit rectangle inside the frame, in the overlay's unit coordinates.
    static func contentsRect(bounds: CGRect, imageSize: CGSize, inset: CGFloat) -> CGRect {
        guard bounds.width > 0, bounds.height > 0, imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let area = bounds.insetBy(dx: inset, dy: inset)
        let scale = min(area.width / imageSize.width, area.height / imageSize.height)
        let w = imageSize.width * scale, h = imageSize.height * scale
        return CGRect(x: (bounds.width - w) / 2 / bounds.width, y: (bounds.height - h) / 2 / bounds.height,
                      width: w / bounds.width, height: h / bounds.height)
    }

    func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect {
        Self.contentsRect(bounds: overlayView.bounds, imageSize: imageSize, inset: inset)
    }

    /// Takes the pointer only over text, a link or a code, or while text is selected and the
    /// pointer is on it; everywhere else the click falls through so the pin can be dragged.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard overlay.analysis != nil, let superview else { return nil }
        if reserved().contains(where: { $0.insetBy(dx: -4, dy: -4).contains(point) }) { return nil }
        guard overlay.bounds.contains(overlay.convert(point, from: superview)) else { return nil }
        let p = analysisPoint(fromSuperview: point)
        if overlay.hasInteractiveItem(at: p) || overlay.hasText(at: p) || overlay.hasDataDetector(at: p) {
            return super.hitTest(point)
        }
        return nil
    }

    /// VisionKit's point queries (`hasText(at:)` and friends) take points with the origin at the
    /// overlay's top left, whatever the view's own flipping; convert from the superview.
    func analysisPoint(fromSuperview point: CGPoint) -> CGPoint {
        let local = overlay.convert(point, from: superview)
        return overlay.isFlipped ? local : CGPoint(x: local.x, y: overlay.bounds.height - local.y)
    }

    /// The picture's place in the frame changes with the pin's size; keep the text on it.
    override func layout() {
        super.layout()
        overlay.setContentsRectNeedsUpdate()
    }

    override func scrollWheel(with event: NSEvent) { superview?.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) { superview?.magnify(with: event) }
}

struct PinView: View {
    @Bindable var model: PinModel
    var close: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private let outer: CGFloat = 16
    private let inset: CGFloat = 5
    static let closeButtonPadding: CGFloat = 10
    static let closeButtonSize: CGFloat = 26

    /// Where the hover close button sits, in the hosting view's coordinates.
    static func closeButtonFrame(in bounds: CGRect, flipped: Bool) -> CGRect {
        let y = flipped ? bounds.minY + closeButtonPadding : bounds.maxY - closeButtonPadding - closeButtonSize
        return CGRect(x: bounds.minX + closeButtonPadding, y: y, width: closeButtonSize, height: closeButtonSize)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: outer, style: .continuous)
        ZStack(alignment: .topLeading) {
            // The picture and its glass fade with the pin's opacity; the controls and the readout
            // stay fully opaque, so the percentage can be read at 20 % too.
            ZStack {
                Image(decorative: model.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(ConcentricRectangle(corners: .concentric(minimum: 6), isUniform: true))
                    .padding(inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Pinned screenshot \(model.url.deletingPathExtension().lastPathComponent)")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if model.reduceTransparency {
                    shape.fill(Look.ground)
                } else {
                    Color.clear.glassEffect(.regular, in: shape)
                }
            }
            .opacity(model.opacity)
            CircleGlassButton(symbol: "xmark", label: "Close pin", pointed: model.overClose, solid: model.reduceTransparency, action: close)
                // Esc and Command-W close a pin from the keyboard, so the button takes no focus ring.
                .focusable(false)
                .padding(Self.closeButtonPadding)
                .opacity(model.hovering ? 1 : 0)
                .allowsHitTesting(model.hovering)
            if let note = model.note {
                // A HUD over any picture: a dark base under clear glass, white text.
                Text(note)
                    .font(Look.font(13, .medium).monospacedDigit())
                    .foregroundStyle(model.reduceTransparency ? Look.text : Look.ice)
                    .contentTransition(.numericText(value: model.opacity))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Capsule().fill(model.reduceTransparency ? Look.ground : Look.ink.opacity(0.78)))
                    .overlay(Capsule().strokeBorder(model.reduceTransparency ? Look.hairline : Look.ice.opacity(0.25), lineWidth: 0.5))
                    .glassEffect(model.reduceTransparency ? .identity : .clear, in: Capsule())
                    .environment(\.colorScheme, model.reduceTransparency ? colorScheme : .dark)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    .allowsHitTesting(false)
            }
        }
        .containerShape(shape)
        .animation(.smooth(duration: 0.2), value: model.hovering)
        .animation(.smooth(duration: 0.2), value: model.note)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Close") { close() }
    }
}

@MainActor
final class PinController {
    static let shared = PinController()
    private var pins: [(panel: PinPanel, model: PinModel)] = []
    private var observers: [NSObjectProtocol] = []

    private static let cascadeStep: CGFloat = 24

    private init() {
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.bringBack() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                self?.pins.forEach { $0.model.reduceTransparency = solid }
            }
        })
    }

    /// A pin whose display went away comes to one that is there.
    private func bringBack() {
        let areas = NSScreen.screens.map(\.visibleFrame)
        for (panel, _) in pins where !areas.contains(where: { $0.intersection(panel.frame).width > 40 && $0.intersection(panel.frame).height > 24 }) {
            guard let area = NSScreen.main?.visibleFrame ?? areas.first else { return }
            panel.setFrameOrigin(Self.origin(for: panel.frame.size, after: nil, in: area))
        }
    }

    /// Where a new pin of `size` opens: centered a little high on an empty screen, otherwise one
    /// step down and to the right of the newest pin. When that would leave the screen, it starts
    /// the cascade over at the centered spot.
    static func origin(for size: CGSize, after previous: CGRect?, in visible: CGRect) -> CGPoint {
        func clamped(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x, visible.minX), max(visible.minX, visible.maxX - size.width)).rounded(),
                    y: min(max(p.y, visible.minY), max(visible.minY, visible.maxY - size.height)).rounded())
        }
        let base = clamped(CGPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2 + visible.height * 0.08))
        guard let previous else { return base }
        let next = CGPoint(x: previous.minX + cascadeStep, y: previous.minY - cascadeStep)
        guard next.x + size.width <= visible.maxX, next.y >= visible.minY else { return base }
        return clamped(next)
    }

    /// Pins the image at `url`. False when the file cannot be read.
    func pin(url: URL) async -> Bool {
        let screen = CardStackController.screenUnderPointer()
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let scale = screen?.backingScaleFactor ?? 2
        let maxPixel = Int(max(visible.width, visible.height) * scale)
        let loaded = await Task.detached(priority: .userInitiated) { () -> (CGImage, CGSize?)? in
            CaptureLoader.fullImage(url, maxPixel: maxPixel).map { ($0, CaptureLoader.pointSize(url)) }
        }.value
        guard let (image, own) = loaded else { return false }
        let points = own ?? CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let size = Self.initialSize(imagePoints: points, visible: visible)
        let model = PinModel(url: url, image: image, pointSize: points)
        model.reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let panel = PinPanel(size: size)
        panel.contentAspectRatio = size
        let host = PinHostingView(rootView: PinView(model: model, close: { [weak self, weak panel] in
            if let panel { self?.close(panel) }
        }))
        host.onPointer = { [weak model, weak host] point in
            guard let model, let host else { return }
            let over = point.map(PinView.closeButtonFrame(in: host.bounds, flipped: host.isFlipped).contains) ?? false
            if model.hovering != (point != nil) { model.hovering = point != nil }
            if model.overClose != over { model.overClose = over }
        }
        // The panel owns this view, so the view's closures hold the panel weakly: a closed pin lets go
        // of its window and its picture.
        host.onScroll = { [weak self, weak model] event in
            if let model { self?.scroll(event, model: model) }
        }
        host.onMagnify = { [weak self, weak panel] event in
            guard let panel else { return }
            self?.magnify(event, panel: panel)
        }
        host.controlFrames = { [weak model, weak host] in
            guard let model, model.hovering, let host else { return [] }
            return [PinView.closeButtonFrame(in: host.bounds, flipped: host.isFlipped)]
        }
        host.onKey = { [weak self, weak panel] event in
            guard let self, let panel else { return false }
            return self.key(event, model: model, panel: panel)
        }
        host.menuProvider = { [weak self, weak panel] in self?.menu(model: model, panel: panel) ?? NSMenu() }
        panel.contentView = host
        if AppSettings.shared.recognizeText {
            let live = PinLiveText(imageSize: CGSize(width: image.width, height: image.height), inset: 5)
            live.frame = host.bounds
            live.reserved = { [weak model, weak host] in
                guard let model, model.hovering, let host else { return [] }
                return [PinView.closeButtonFrame(in: host.bounds, flipped: host.isFlipped)]
            }
            host.addSubview(live)
            model.liveText = live
            live.analyze(image)
        }
        // Each new pin steps down and to the right from the newest pin on this screen.
        let previous = pins.last(where: { $0.panel.frame.intersects(visible) })?.panel.frame
        pins.append((panel, model))
        setDown(panel, in: CGRect(origin: Self.origin(for: size, after: previous, in: visible), size: size))
        return true
    }

    /// A pin comes up from a little smaller, as if it were set down on the screen.
    private func setDown(_ panel: PinPanel, in target: CGRect) {
        let settles = MotionPolicy.current().full
        panel.alphaValue = 0
        panel.setFrame(settles ? target.insetBy(dx: target.width * 0.03, dy: target.height * 0.03) : target, display: true)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = settles ? 0.24 : 0.15
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().alphaValue = 1
            if settles { panel.animator().setFrame(target, display: true) }
        }
        Haptics.shared.perform(.commit)
    }

    /// The image's own point size, shrunk to fit in 60 % of the screen. One narrower than 160 points is
    /// enlarged to that, as far as its height leaves room.
    private static func initialSize(imagePoints: CGSize, visible: CGRect) -> CGSize {
        let inset: CGFloat = 10
        let w = max(imagePoints.width, 1), h = max(imagePoints.height, 1)
        let fit = min(visible.width * 0.6 / w, visible.height * 0.6 / h)
        let scale = min(fit, max(1, 160 / w))
        return CGSize(width: max(48, (w * scale + inset).rounded()), height: max(48, (h * scale + inset).rounded()))
    }

    private func close(_ panel: PinPanel) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                guard let self else { return }
                self.pins.first { $0.panel === panel }?.model.liveText?.cancel()
                self.pins.removeAll { $0.panel === panel }
            }
        })
    }

    /// Opacity from a two-finger scroll: up for more solid, down for more see-through.
    private func adjustOpacity(_ model: PinModel, by delta: Double) {
        let old = model.opacity
        let new = min(1, max(PinModel.minOpacity, old + delta))
        guard new != old else { return }
        // The view applies the opacity to the picture and glass; the window stays opaque so the
        // readout does not fade with it.
        model.opacity = new
        model.liveText?.alphaValue = new
        if (new == 1 || new == PinModel.minOpacity) && old != new { Haptics.shared.perform(.limit) }
        model.flash(model.percent)
    }

    private func scroll(_ event: NSEvent, model: PinModel) {
        guard event.momentumPhase.isEmpty else { return }
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.004 : event.scrollingDeltaY * 0.05
        // Natural scrolling: fingers up gives a negative delta; up should mean more solid.
        let fingersUp = event.isDirectionInvertedFromDevice ? -dy : dy
        adjustOpacity(model, by: fingersUp)
    }

    private func magnify(_ event: NSEvent, panel: PinPanel) {
        let factor = 1 + event.magnification
        let frame = panel.frame
        guard let visible = panel.screen?.visibleFrame, frame.width > 0, frame.height > 0 else { return }
        let most = min(visible.width / frame.width, visible.height / frame.height), least = panel.least.width / frame.width
        let scale = min(max(factor, least), max(most, least))
        let w = frame.width * scale, h = frame.height * scale
        panel.setFrame(CGRect(x: frame.midX - w / 2, y: frame.midY - h / 2, width: w, height: h).integral, display: true)
    }

    private func key(_ event: NSEvent, model: PinModel, panel: PinPanel) -> Bool {
        let cmd = event.modifierFlags.contains(.command)
        switch (event.keyCode, cmd, event.charactersIgnoringModifiers?.lowercased()) {
        case (53, _, _): close(panel); return true // Esc
        case (_, true, "w"): close(panel); return true
        case (_, true, "c"):
            // With text selected, Command-C copies that text, as everywhere else on the Mac.
            if let selected = model.liveText?.selectedText, !selected.isEmpty {
                Clipboard.copy(text: selected)
            } else {
                copy(model)
            }
            model.flash("Copied")
            VoiceOver.announce("Copied")
            return true
        default: return false
        }
    }

    /// Copies the pinned picture: the file when it is still there, otherwise the pixels the pin
    /// holds, so a pin outlives its file being moved or trashed.
    private func copy(_ model: PinModel) {
        Task {
            if await Clipboard.copy(model.url, kind: .image) { return }
            let image = model.image, points = model.pointSize
            let png = await Task.detached(priority: .userInitiated) { Clipboard.pngData(of: image, pointSize: points) }.value
            if let png { Clipboard.copy(png: png) }
        }
    }

    private func menu(model: PinModel, panel: PinPanel?) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ActionItem("Copy", symbol: "doc.on.doc", key: "c") { [weak self] in self?.copy(model); model.flash("Copied") })
        if let live = model.liveText, live.hasText {
            menu.addItem(ActionItem("Copy All Text", symbol: "text.viewfinder") { Clipboard.copy(text: live.allText); model.flash("Copied") })
        }
        if FileManager.default.fileExists(atPath: model.url.path) {
            menu.addItem(ActionItem("Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([model.url]) })
        }
        menu.addItem(.separator())
        for value in [100, 75, 50, 25] {
            menu.addItem(ActionItem("Opacity \(value)%", on: Int((model.opacity * 100).rounded()) == value) { [weak self] in
                self?.adjustOpacity(model, by: Double(value) / 100 - model.opacity)
            })
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("Close", symbol: "xmark", key: "w") { [weak self, weak panel] in
            if let panel { self?.close(panel) }
        })
        return menu
    }
}
