import Darwin
import AppKit
import SwiftUI
import os

/// A borderless panel that floats above other windows without taking focus.
final class CardPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        hidesOnDeactivate = false
        // Hide Others, or a hidden launch, must not take this off the screen.
        canHide = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false // SwiftUI draws the card's own shadow under its glass.
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setAccessibilityLabel("Shotcard captures")
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Hosts the stack and reports the pointer and two-finger swipes, which SwiftUI cannot see
/// with phases in a panel that never becomes key.
final class StackHostingView: NSHostingView<StackView> {
    var onPointer: ((CGPoint?) -> Void)?
    var onScroll: ((NSEvent, CGPoint) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.userInfo?["shotcard"] != nil {
            removeTrackingArea(area)
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: ["shotcard": true]))
    }

    /// The event's place in panel coordinates, origin bottom-left, which is what `StackLayout` measures in.
    /// A hosting view is flipped, so its own coordinates count down from the top.
    private func stackPoint(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return isFlipped ? CGPoint(x: point.x, y: bounds.height - point.y) : point
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onPointer?(stackPoint(event))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onPointer?(stackPoint(event))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onPointer?(nil)
    }

    override func scrollWheel(with event: NSEvent) {
        onScroll?(event, stackPoint(event))
    }
}

/// Owns the corner panel and everything that happens to the stack in it.
@MainActor
final class CardStackController {
    let stack = StackModel()
    var handlers = CardHandlers()
    /// The visible frame to place cards in.
    var visibleFrameProvider: () -> CGRect? = { CardStackController.screenUnderPointer()?.visibleFrame }
    /// The whole frame of the display the cards are on.
    var screenFrameFor: (CGRect) -> CGRect? = { visible in NSScreen.screens.first { $0.frame.contains(visible) }?.frame }
    var windowLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    var settings: () -> (duration: CardDuration, corner: CardCorner) = {
        (AppSettings.shared.duration, AppSettings.shared.corner)
    }
    /// Counts open sheets and windows that the stack waits for (a Save panel).
    var busy = 0 { didSet { if busy == 0 { scheduleDismiss() } else { dismissTask?.cancel() } } }

    private(set) var panel: CardPanel?
    private(set) var host: StackHostingView?
    private var visibleFrame: CGRect?
    private var dismissTask: Task<Void, Never>?
    private var expandTask: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    private var swipe = SwipeTracker()
    private weak var swipeCard: CardModel?
    private var swipeStall: Task<Void, Never>?
    /// How long a swipe may go without an event before it is finished for the fingers.
    static let swipeStallSeconds: Double = 3
    /// Where the pointer last was over the panel, so hover follows the cards when the stack
    /// changes under a resting pointer.
    private var lastPointer: CGPoint?
    private var observers: [NSObjectProtocol] = []
    private let log = Logger(subsystem: "info.gabrimatic.shotcard", category: "cards")

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            // Turning VoiceOver off hands the cards back to the timer.
            MainActor.assumeIsolated { self?.refreshEnvironment(); self?.scheduleDismiss() }
        })
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshEnvironment() }
            })
        }
    }

    static func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// A motion policy, in place of the system's.
    var forcedPolicy: MotionPolicy?

    func refreshEnvironment() {
        stack.policy = forcedPolicy ?? MotionPolicy.current()
        let ws = NSWorkspace.shared
        stack.reduceTransparency = ws.accessibilityDisplayShouldReduceTransparency
        stack.increaseContrast = ws.accessibilityDisplayShouldIncreaseContrast
        stack.voiceOver = ws.isVoiceOverEnabled
        stack.gifskiInstalled = GifskiLauncher.isInstalled
    }

    // MARK: Presenting

    @discardableResult
    func present(_ capture: Capture) -> CardModel {
        refreshEnvironment()
        let (_, corner) = settings()
        let card = CardModel(capture: capture)
        let firstCard = stack.cards.isEmpty
        if firstCard {
            stack.corner = corner
            stack.expanded = false
            visibleFrame = visibleFrameProvider()
        }
        ensurePanel()
        // A capture landing mid-swipe settles that swipe first: the new card takes the front,
        // and the rest of the gesture must not move or dismiss a card that is now behind it.
        settleSwipe()
        var overflow: [CardModel] = []
        if stack.cards.count >= StackLayout.maxCards {
            overflow = Array(stack.cards.prefix(stack.cards.count - StackLayout.maxCards + 1))
        }
        resizePanel(count: stack.cards.count - overflow.count + 1, expanded: stack.expanded, growOnly: !firstCard)
        // Every arrival makes sure the panel is on screen, so a panel the system dropped never hides a card.
        if firstCard || panel?.isVisible != true { panel?.orderFrontRegardless() }
        log.info("card shown: \(self.stack.cards.count + 1 - overflow.count, privacy: .public) in stack, panel visible=\(self.panel?.isVisible ?? false, privacy: .public)")
        withAnimation(stack.policy.arrival) {
            stack.cards.removeAll { c in overflow.contains { $0 === c } }
            stack.cards.append(card)
        } completion: { [weak self] in
            self?.settlePanelSize()
            self?.refreshHover()
        }
        // Hand the hover over once the new card is on screen: the card that moved away loses its
        // controls now, and the card under the pointer gains them on the next pass, so its
        // controls fade in rather than being inserted already shown (which SwiftUI never draws).
        if stack.pointerInside {
            if stack.hoveredID != nil { stack.hoveredID = nil }
            DispatchQueue.main.async { [weak self] in self?.refreshHover() }
        }
        VoiceOver.announce(capture.kind == .image ? "Screenshot copied" : "Screen recording copied")
        scheduleDismiss()
        return card
    }

    func remove(_ card: CardModel, exit: CardExit) {
        guard stack.cards.contains(where: { $0 === card }) else { return }
        if swipeCard === card { swipeCard = nil }
        card.exit = exit
        // Let the new exit style reach the view before the card leaves, so its removal
        // transition is the right one.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            withAnimation(self.stack.policy.layout) {
                self.stack.cards.removeAll { $0 === card }
                if self.stack.cards.count < 2 { self.stack.expanded = false }
                if self.stack.hoveredID == card.id { self.stack.hoveredID = nil }
            } completion: { [weak self] in
                self?.settlePanelSize()
                self?.refreshHover()
                // The last card took its pictures with it: give that memory back.
                if self?.stack.cards.isEmpty == true {
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(3))
                        malloc_zone_pressure_relief(nil, 0)
                    }
                }
            }
            self.refreshHover()
        }
    }

    func dismissAll(exit: CardExit = .fade) {
        for card in stack.cards { remove(card, exit: exit) }
    }

    /// Shows a short confirmation on a card, then clears it.
    func flash(_ feedback: CardFeedback, on card: CardModel, seconds: Double = 1.4, then: (() -> Void)? = nil) {
        card.feedback = feedback
        dismissTask?.cancel()
        Task { [weak self, weak card] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, let card, card.feedback == feedback else { return }
            card.feedback = nil
            if let then { then() } else { self.scheduleDismiss() }
        }
    }

    // MARK: Panel

    private func ensurePanel() {
        if panel != nil { return }
        let panel = CardPanel()
        panel.level = windowLevel
        let host = StackHostingView(rootView: StackView(stack: stack, handlers: handlers))
        host.sizingOptions = []
        host.onPointer = { [weak self] point in self?.pointerMoved(point) }
        host.onScroll = { [weak self] event, point in self?.handleScroll(event, at: point) }
        panel.contentView = host
        self.panel = panel
        self.host = host
    }

    /// Rebuilds the root view when the handlers change.
    func reloadHandlers() {
        host?.rootView = StackView(stack: stack, handlers: handlers)
    }

    /// Grows the panel at once (new space is transparent), shrinks it only once motion ends.
    private func resizePanel(count: Int, expanded: Bool, growOnly: Bool) {
        guard let panel, let visibleFrame else { return }
        let extra = StackLayout.edgeExtra(visibleFrame: visibleFrame, screenFrame: screenFrameFor(visibleFrame), corner: stack.corner)
        if stack.edgeExtra != extra { stack.edgeExtra = extra }
        let needed = StackLayout.panelSize(count: count, expanded: expanded, edgeExtra: extra)
        let current = panel.frame.size
        let size = growOnly ? CGSize(width: needed.width, height: max(needed.height, current.height)) : needed
        let frame = StackLayout.panelFrame(size: size, visibleFrame: visibleFrame, corner: stack.corner, edgeExtra: extra)
        if frame != panel.frame {
            panel.setFrame(frame, display: true)
            host?.layoutSubtreeIfNeeded()
        }
    }

    private func settlePanelSize() {
        guard let panel else { return }
        if stack.cards.isEmpty {
            panel.orderOut(nil)
            dismissTask?.cancel()
            expandTask?.cancel()
            expandTask = nil
            collapseTask?.cancel()
            stack.pointerInside = false
            stack.hoveredID = nil
            stack.pointer = nil
            stack.expanded = false
            lastPointer = nil
            return
        }
        resizePanel(count: stack.cards.count, expanded: stack.expanded, growOnly: false)
    }

    private func screensChanged() {
        guard panel?.isVisible == true else { return }
        let screens = NSScreen.screens
        // Stay on the same display while it exists; otherwise move to the one with the pointer.
        if let current = visibleFrame, let match = screens.first(where: { $0.frame.intersects(current) }) {
            visibleFrame = match.visibleFrame
        } else {
            visibleFrame = visibleFrameProvider()
        }
        resizePanel(count: stack.cards.count, expanded: stack.expanded, growOnly: false)
    }

    // MARK: Hover

    private func pointerMoved(_ point: CGPoint?) {
        lastPointer = point
        // The transparent margin around the stack (room for the shadow and the badge) is not the
        // stack: a pointer resting there neither keeps the cards nor shows their controls.
        guard let point, StackLayout.contains(point, count: stack.cards.count, expanded: stack.expanded,
                                              leadingExtra: stack.corner == .bottomLeft ? stack.edgeExtra : 0) else {
            stack.pointerInside = false
            stack.hoveredID = nil
            stack.pointer = nil
            expandTask?.cancel()
            expandTask = nil
            if stack.expanded {
                collapseTask?.cancel()
                collapseTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(320))
                    guard let self, !Task.isCancelled, !self.stack.pointerInside else { return }
                    self.setExpanded(false)
                }
            }
            scheduleDismiss()
            return
        }
        if !stack.pointerInside {
            stack.pointerInside = true
            dismissTask?.cancel()
            collapseTask?.cancel()
        }
        // The same point the way SwiftUI counts it, down from the top of the panel.
        stack.pointer = CGPoint(x: point.x, y: (host?.bounds.height ?? 0) - point.y)
        let depth = StackLayout.depth(at: point, count: stack.cards.count, expanded: stack.expanded, leadingExtra: stack.corner == .bottomLeft ? stack.edgeExtra : 0)
        let id = depth.map { stack.ordered[$0].id }
        if stack.hoveredID != id { stack.hoveredID = id }
        // Fan out after a short rest on the stack, so a pointer passing by does not.
        if !stack.expanded, stack.cards.count > 1, depth != nil, expandTask == nil {
            expandTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(110))
                guard let self, !Task.isCancelled else { return }
                self.expandTask = nil
                if self.stack.pointerInside, self.stack.cards.count > 1 { self.setExpanded(true) }
            }
        }
    }

    /// Hit-tests the resting pointer again after the stack changed under it (a capture arrived,
    /// a card left), so the controls show on the card that is under the pointer now.
    func refreshHover() {
        guard stack.pointerInside, let point = lastPointer else { return }
        let depth = StackLayout.depth(at: point, count: stack.cards.count, expanded: stack.expanded,
                                      leadingExtra: stack.corner == .bottomLeft ? stack.edgeExtra : 0)
        let id = depth.map { stack.ordered[$0].id }
        if stack.hoveredID != id { stack.hoveredID = id }
    }


    func setExpanded(_ expanded: Bool) {
        guard stack.expanded != expanded else { return }
        if expanded { resizePanel(count: stack.cards.count, expanded: true, growOnly: true) }
        withAnimation(stack.policy.layout) {
            stack.expanded = expanded
        } completion: { [weak self] in
            self?.settlePanelSize()
        }
    }

    // MARK: Swipe

    /// A scroll over the panel, with its point in panel coordinates.
    func handleScroll(_ event: NSEvent, at point: CGPoint) {
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            swipeCard = StackLayout.depth(at: point, count: stack.cards.count, expanded: stack.expanded, leadingExtra: stack.corner == .bottomLeft ? stack.edgeExtra : 0)
                .map { stack.ordered[$0] }
        }
        let output = swipe.handle(phase: event.phase, momentumPhase: event.momentumPhase,
                                  dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                                  precise: event.hasPreciseScrollingDeltas, inverted: event.isDirectionInvertedFromDevice,
                                  towardEdge: stack.corner.edgeSign, time: event.timestamp)
        applySwipe(output)
    }

    /// Applies a tracker result to the card under the gesture.
    func applySwipe(_ output: SwipeTracker.Output) {
        guard let card = swipeCard else { return }
        switch output {
        case .ignored:
            break
        case .moved(let offset, let crossed):
            dismissTask?.cancel()
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { card.swipeOffset = offset * stack.corner.edgeSign }
            if let crossed {
                Haptics.shared.perform(.threshold)
                card.swipeArmed = crossed
            }
            watchSwipe(card)
        case .ended(let dismiss):
            swipeStall?.cancel()
            swipeCard = nil
            card.swipeArmed = false
            if dismiss {
                remove(card, exit: .swipe)
            } else {
                markSettling()
                withAnimation(stack.policy.settle) { card.swipeOffset = 0 }
                scheduleDismiss()
            }
        }
    }

    /// A swipe whose end never arrives (the events stopped coming) is finished the way lifting the
    /// fingers would finish it: past the threshold the card leaves, short of it the card springs back.
    /// A card is never left hanging off to the side.
    private func watchSwipe(_ card: CardModel) {
        swipeStall?.cancel()
        swipeStall = Task { [weak self, weak card] in
            try? await Task.sleep(for: .seconds(Self.swipeStallSeconds))
            guard let self, let card, !Task.isCancelled, self.swipeCard === card else { return }
            self.swipe.cancel()
            self.applySwipe(.ended(dismiss: card.swipeArmed))
        }
    }

    /// Ends a swipe in progress without dismissing: the card springs back and the rest of
    /// that gesture is ignored.
    func settleSwipe() {
        guard let card = swipeCard else { return }
        swipeStall?.cancel()
        swipeCard = nil
        swipe.cancel()
        card.swipeArmed = false
        if card.swipeOffset != 0 {
            markSettling()
            withAnimation(stack.policy.settle) { card.swipeOffset = 0 }
        }
    }

    private var settleTask: Task<Void, Never>?

    private func markSettling() {
        stack.settlingSwipe = true
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.stack.settlingSwipe = false
        }
    }

    // MARK: Auto-dismiss

    /// Whether VoiceOver is running right now.
    var voiceOverRunning: () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled }
    private var keepsCards: Bool { stack.voiceOver || voiceOverRunning() }

    /// Starts the countdown that clears the stack. It never runs while the pointer is over the
    /// stack, a panel is open, or VoiceOver is on: VoiceOver focus does not move the pointer, and
    /// a card that leaves while someone is moving through its controls fails the timing rule
    /// (WCAG 2.2.1, HIG). With VoiceOver the cards stay until dismissed.
    func scheduleDismiss() {
        dismissTask?.cancel()
        let (duration, _) = settings()
        guard duration != .untilDismissed, !stack.cards.isEmpty, !stack.pointerInside, busy == 0, !keepsCards else { return }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration.rawValue))
            guard let self, !Task.isCancelled, !self.stack.pointerInside, self.busy == 0, !self.keepsCards else { return }
            if self.stack.cards.contains(where: { $0.feedback != nil || $0.swipeOffset != 0 }) {
                self.scheduleDismiss()
                return
            }
            self.dismissAll(exit: .fade)
        }
    }
}
