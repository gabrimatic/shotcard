import AppKit
import Darwin
import SwiftUI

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
        // Joining all applications keeps the cards in place in Stage Manager while a window of Shotcard is
        // open: the app is a regular one then, and its other windows go to the strip when it steps back.
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle]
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
    var onMenu: ((CGPoint) -> NSMenu?)?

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

    override func menu(for event: NSEvent) -> NSMenu? { onMenu?(stackPoint(event)) }
}

/// Owns the corner panel and everything that happens to the stack in it.
@MainActor
final class CardStackController {
    let stack = StackModel()
    var handlers = CardHandlers()
    /// Counts what the stack waits for: a Save panel, a drag, an open menu.
    var busy = 0 { didSet { if busy == 0 { scheduleDismiss() } } }

    private let settings = AppSettings.shared
    private var panel: CardPanel?
    private var host: StackHostingView?
    /// The part of the display the cards are on that is free of the Dock and the menu bar.
    private var visibleFrame: CGRect?
    private var countdown: Task<Void, Never>?
    private var pointerWatch: Task<Void, Never>?
    private var expandTask: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    private var shiftTask: Task<Void, Never>?
    private var swipe = SwipeTracker()
    private weak var swipeCard: CardModel?
    private var swipeStall: Task<Void, Never>?
    /// How long a swipe may go without an event before it is finished for the fingers.
    private static let swipeStallSeconds: Double = 3
    /// Where the pointer last was over the panel, so hover follows the cards when the stack
    /// changes under a resting pointer.
    private var lastPointer: CGPoint?
    private var observers: [NSObjectProtocol] = []
    private let log = AppFacts.log("cards")

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            // Turning VoiceOver off hands the cards back to the countdown.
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

    private func refreshEnvironment() {
        stack.policy = MotionPolicy.current()
        let ws = NSWorkspace.shared
        stack.reduceTransparency = ws.accessibilityDisplayShouldReduceTransparency
        stack.increaseContrast = ws.accessibilityDisplayShouldIncreaseContrast
        stack.voiceOver = ws.isVoiceOverEnabled
        stack.gifskiInstalled = GifskiLauncher.appURL != nil
    }

    // MARK: Presenting

    /// Springs a card in. `copied` says whether the capture went on the clipboard, or is nil when that
    /// was not tried.
    @discardableResult
    func present(_ capture: Capture, copied: Bool?) -> CardModel {
        refreshEnvironment()
        let card = CardModel(capture: capture)
        let firstCard = stack.cards.isEmpty
        let here = Self.screenUnderPointer()?.visibleFrame
        // The cards come to the display the pointer is on, those that are up already too.
        let moving = !firstCard && !stack.pointerInside && here != visibleFrame
        if firstCard {
            stack.corner = settings.corner
            stack.expanded = false
        }
        if firstCard || moving { visibleFrame = here }
        ensurePanel()
        // A capture landing mid-swipe settles that swipe first: the new card takes the front,
        // and the rest of the gesture must not move or dismiss a card that is now behind it.
        settleSwipe()
        let room = StackLayout.capacity(visibleHeight: visibleFrame?.height ?? 800)
        let overflow = Array(stack.cards.prefix(max(0, stack.cards.count - room + 1)))
        resizePanel(count: stack.cards.count - overflow.count + 1, expanded: stack.expanded, growOnly: !firstCard && !moving)
        // Every arrival makes sure the panel is on screen, so a panel the system dropped never hides a card.
        if firstCard || panel?.isVisible != true { panel?.orderFrontRegardless() }
        log.info("card shown: \(self.stack.cards.count + 1 - overflow.count, privacy: .public) in stack, panel visible=\(self.panel?.isVisible ?? false, privacy: .public)")
        card.justCopied = copied == true
        withAnimation(stack.policy.arrival) {
            stack.cards.removeAll { c in overflow.contains { $0 === c } }
            stack.cards.append(card)
        } completion: { [weak self] in
            self?.settlePanelSize()
            self?.refreshHover()
        }
        overflow.forEach { stack.forget($0.id) }
        // Hand the hover over once the new card is on screen: the card that moved away loses its
        // controls now, and the card under the pointer gains them on the next pass, so its
        // controls fade in rather than being inserted already shown (which SwiftUI never draws).
        if stack.pointerInside {
            if stack.hoveredID != nil { stack.hoveredID = nil }
            DispatchQueue.main.async { [weak self] in self?.refreshHover() }
            holdControls()
        }
        if copied == false {
            flash(.failed("Couldn’t copy"), on: card, seconds: 4)
        } else if card.justCopied {
            Task { [weak card] in
                try? await Task.sleep(for: .seconds(1.8))
                card?.justCopied = false
            }
        }
        let what = capture.kind == .image ? "Screenshot" : "Screen recording"
        VoiceOver.announce(copied == false ? "\(what) could not be copied" : copied == true ? "\(what) copied" : "\(what) shown")
        scheduleDismiss()
        return card
    }

    /// The card of this file, when it is up already: it stays for its whole time again. False when there is none.
    func bringForward(_ url: URL) -> Bool {
        guard let card = stack.cards.first(where: { $0.capture.url == url && $0.exit == .none }) else { return false }
        flash(CardFeedback(symbol: "photo", text: "Latest capture"), on: card)
        return true
    }

    /// The corner or the time changed in Settings: cards that are up follow.
    func settingsChanged() {
        guard !stack.cards.isEmpty else { return }
        if stack.corner != settings.corner {
            stack.corner = settings.corner
            resizePanel(count: stack.cards.count, expanded: stack.expanded, growOnly: false)
        }
        scheduleDismiss()
    }

    /// Controls come back once the cards rest in their new places.
    private func holdControls() {
        stack.shifting = true
        shiftTask?.cancel()
        shiftTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled, let self else { return }
            self.stack.shifting = false
            self.refreshHover()
        }
    }

    func remove(_ card: CardModel, exit: CardExit) {
        guard stack.cards.contains(where: { $0 === card }) else { return }
        if swipeCard === card { swipeCard = nil }
        card.exit = exit
        if stack.pointerInside { holdControls() }
        // Let the new exit style reach the view before the card leaves, so its removal
        // transition is the right one.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            withAnimation(self.stack.policy.layout) {
                self.stack.cards.removeAll { $0 === card }
                self.stack.forget(card.id)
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
    func flash(_ feedback: CardFeedback, on card: CardModel, seconds: Double = 1.4) {
        card.feedback = feedback
        card.justCopied = false
        Task { [weak self, weak card] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, let card, card.feedback == feedback else { return }
            card.feedback = nil
            self.scheduleDismiss()
        }
    }

    // MARK: Panel

    private func ensurePanel() {
        if panel != nil { return }
        let panel = CardPanel()
        let host = StackHostingView(rootView: StackView(stack: stack, handlers: handlers))
        host.sizingOptions = []
        host.onPointer = { [weak self] point in self?.pointerMoved(point) }
        host.onScroll = { [weak self] event, point in self?.handleScroll(event, at: point) }
        host.onMenu = { [weak self] point in
            guard let self, let card = self.card(at: point) else { return nil }
            return self.handlers.menu(card)
        }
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
        let screen = NSScreen.screens.first { $0.frame.contains(visibleFrame) }?.frame
        let extra = StackLayout.edgeExtra(visibleFrame: visibleFrame, screenFrame: screen, corner: stack.corner)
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
            countdown?.cancel()
            pointerWatch?.cancel()
            pointerWatch = nil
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
            visibleFrame = Self.screenUnderPointer()?.visibleFrame
        }
        resizePanel(count: stack.cards.count, expanded: stack.expanded, growOnly: false)
    }

    // MARK: Hover

    private var leadingExtra: CGFloat { stack.corner == .bottomLeft ? stack.edgeExtra : 0 }

    /// The card at a point in panel coordinates (origin bottom-left).
    private func card(at point: CGPoint) -> CardModel? {
        StackLayout.depth(at: point, count: stack.cards.count, expanded: stack.expanded, leadingExtra: leadingExtra).map { stack.ordered[$0] }
    }

    private func isOnStack(_ point: CGPoint) -> Bool {
        StackLayout.contains(point, count: stack.cards.count, expanded: stack.expanded, leadingExtra: leadingExtra)
    }

    /// Where the pointer really is, whatever events came. A card can arrive under a resting pointer, which
    /// sends no event, and the word that the pointer left can get lost (Mission Control, a Space change).
    private var pointerIsOnStack: Bool {
        guard let panel, panel.isVisible else { return false }
        let mouse = NSEvent.mouseLocation
        return isOnStack(CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY))
    }

    private func pointerMoved(_ point: CGPoint?) {
        lastPointer = point
        // The transparent margin around the stack (room for the shadow and the badge) is not the
        // stack: a pointer resting there neither keeps the cards nor shows their controls.
        guard let point, isOnStack(point) else {
            pointerWatch?.cancel()
            pointerWatch = nil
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
            countdown?.cancel()
            collapseTask?.cancel()
            watchPointer()
        }
        // The same point the way SwiftUI counts it, down from the top of the panel.
        stack.pointer = CGPoint(x: point.x, y: (host?.bounds.height ?? 0) - point.y)
        let under = card(at: point)
        if stack.hoveredID != under?.id { stack.hoveredID = under?.id }
        // Fan out after a short rest on the stack, so a pointer passing by does not.
        if !stack.expanded, stack.cards.count > 1, under != nil, expandTask == nil {
            expandTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(110))
                guard let self, !Task.isCancelled else { return }
                self.expandTask = nil
                if self.stack.pointerInside, self.stack.cards.count > 1 { self.setExpanded(true) }
            }
        }
    }

    /// While the pointer is said to be on the stack, checks now and then that it is, so a lost exit never
    /// leaves cards up for good.
    private func watchPointer() {
        pointerWatch?.cancel()
        pointerWatch = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.stack.pointerInside else { return }
                if self.busy == 0, !self.pointerIsOnStack { return self.pointerMoved(nil) }
            }
        }
    }

    /// Hit-tests the resting pointer again after the stack changed under it (a capture arrived,
    /// a card left), so the controls show on the card that is under the pointer now.
    private func refreshHover() {
        guard stack.pointerInside, let point = lastPointer else { return }
        stack.pointer = CGPoint(x: point.x, y: (host?.bounds.height ?? 0) - point.y)
        let id = card(at: point)?.id
        if stack.hoveredID != id { stack.hoveredID = id }
        stack.resolvePointed()
    }

    private func setExpanded(_ expanded: Bool) {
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
    private func handleScroll(_ event: NSEvent, at point: CGPoint) {
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            swipeCard = card(at: point)
        }
        let output = swipe.handle(phase: event.phase, momentumPhase: event.momentumPhase,
                                  dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                                  precise: event.hasPreciseScrollingDeltas, inverted: event.isDirectionInvertedFromDevice,
                                  towardEdge: stack.corner.edgeSign, time: event.timestamp)
        applySwipe(output)
    }

    /// Applies a tracker result to the card under the gesture.
    private func applySwipe(_ output: SwipeTracker.Output) {
        guard let card = swipeCard else { return }
        switch output {
        case .ignored:
            break
        case .moved(let offset, let crossed):
            countdown?.cancel()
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
    private func settleSwipe() {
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

    // MARK: Countdown

    /// What keeps the cards up whatever the time: the pointer on them, something open, a gesture or a
    /// confirmation, and VoiceOver. VoiceOver focus does not move the pointer, and a card that leaves while
    /// someone is moving through its controls fails the timing rule (WCAG 2.2.1, HIG).
    private var isHeld: Bool {
        busy > 0 || stack.voiceOver || NSWorkspace.shared.isVoiceOverEnabled || pointerIsOnStack
            || stack.cards.contains { $0.feedback != nil || $0.swipeOffset != 0 }
    }

    /// Starts the countdown that clears the stack, from the beginning. When it runs out while something
    /// holds the cards, it runs again.
    private func scheduleDismiss() {
        countdown?.cancel()
        let duration = settings.duration
        guard duration != .untilDismissed, !stack.cards.isEmpty, !stack.pointerInside else { return }
        countdown = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(duration.rawValue))
                guard let self, !Task.isCancelled, !self.stack.pointerInside else { return }
                if !self.isHeld { return self.dismissAll(exit: .fade) }
            }
        }
    }
}
