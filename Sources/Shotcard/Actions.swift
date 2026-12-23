import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What each card button does.
@MainActor
final class CardActions: NSObject, NSMenuDelegate {
    private let cards: CardStackController
    private let pasteboard = NSPasteboard.general
    private let log = AppFacts.log("actions")

    init(cards: CardStackController) {
        self.cards = cards
        super.init()
    }

    /// Wires every card button to this object.
    func install() {
        var h = CardHandlers()
        h.copy = { [weak self] in self?.copy($0) }
        h.saveAs = { [weak self] in self?.saveAs($0) }
        h.reveal = { [weak self] in self?.reveal($0) }
        h.annotate = { [weak self] in self?.annotate($0) }
        h.copyText = { [weak self] in self?.copyText($0) }
        h.openLink = { [weak self] in self?.openLink($0) }
        h.runInsight = { [weak self] in self?.runInsight($0) }
        h.copyDescription = { [weak self] in self?.copyDescription($0) }
        h.pin = { [weak self] in self?.pin($0) }
        h.trash = { [weak self] in self?.trash($0) }
        h.trim = { [weak self] in self?.trim($0) }
        h.gif = { [weak self] in self?.gif($0) }
        h.close = { [weak self] in self?.cards.remove($0, exit: .fade) }
        h.menu = { [weak self] in self?.menu(for: $0) }
        h.dragSource = { [weak self] card in
            AnyView(DragSourceRepresentable(
                url: card.capture.url, isImage: card.capture.kind == .image, image: card.capture.thumbnail,
                edgeSign: self?.cards.stack.corner.edgeSign ?? 1,
                // While a confirmation shows on the card, a second click (a double click on Copy) is not
                // a wish to open the editor. Neither is one on a card that is still sliding into place.
                onClick: { if card.feedback == nil, self?.cards.stack.shifting == false { self?.open(card) } },
                onDragStarted: {
                    card.lifted = true
                    self?.cards.busy += 1
                },
                onDragEnded: { dropped, pastEdge in
                    guard let self else { return }
                    card.lifted = false
                    self.cards.busy = max(0, self.cards.busy - 1)
                    if dropped { self.cards.remove(card, exit: .dropped) }
                    else if pastEdge { self.cards.remove(card, exit: .swipe) }
                }))
        }
        cards.handlers = h
        cards.reloadHandlers()
    }

    // MARK: Menu

    /// Everything the card offers, by name, on a right click.
    private func menu(for card: CardModel) -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        let isImage = card.capture.kind == .image
        if let action = card.insight?.action {
            menu.addItem(ActionItem(action.title, symbol: action.symbol) { [weak self] in self?.runInsight(card) })
            menu.addItem(.separator())
        }
        menu.addItem(ActionItem(isImage ? "Copy" : "Copy File", symbol: "doc.on.doc") { [weak self] in self?.copy(card) })
        menu.addItem(ActionItem("Save As…", symbol: "square.and.arrow.down") { [weak self] in self?.saveAs(card) })
        if isImage { menu.addItem(ActionItem("Pin to Screen", symbol: "pin") { [weak self] in self?.pin(card) }) }
        menu.addItem(.separator())
        for tool in cards.handlers.tools(for: card, gifski: cards.stack.gifskiInstalled) where tool.enabled {
            menu.addItem(ActionItem(tool.label, symbol: tool.symbol) { tool.action() })
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("Close", symbol: "xmark") { [weak self] in self?.cards.remove(card, exit: .fade) })
        if cards.stack.cards.count > 1 {
            menu.addItem(ActionItem("Close All", symbol: "xmark.circle") { [weak self] in self?.cards.dismissAll() })
        }
        return menu
    }

    /// The cards stay while the menu is open, wherever the pointer goes.
    func menuWillOpen(_ menu: NSMenu) { cards.busy += 1 }
    func menuDidClose(_ menu: NSMenu) { cards.busy = max(0, cards.busy - 1) }

    // MARK: Actions

    /// False, with a message on the card, when the file is gone.
    private func exists(_ card: CardModel) -> Bool {
        if FileManager.default.fileExists(atPath: card.capture.url.path) { return true }
        cards.flash(CardFeedback(symbol: "questionmark.folder", text: "File moved or deleted", isError: true), on: card)
        return false
    }

    /// Starts something that takes the card's file, unless it is taken already or gone.
    private func begin(_ card: CardModel) -> Bool {
        guard !card.acting, card.exit == .none, exists(card) else { return false }
        card.acting = true
        return true
    }

    private func copy(_ card: CardModel) {
        guard exists(card) else { return }
        Task {
            let ok = await Clipboard.copy(card.capture.url, kind: card.capture.kind, to: pasteboard)
            cards.flash(ok ? .copied : .failed("Couldn’t copy"), on: card)
        }
    }

    private func saveAs(_ card: CardModel) {
        guard begin(card) else { return }
        let source = card.capture.url
        let panel = NSSavePanel()
        panel.nameFieldStringValue = source.lastPathComponent
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if let type = UTType(filenameExtension: source.pathExtension) { panel.allowedContentTypes = [type] }
        cards.busy += 1
        // On the display the card is on (the pointer is on the card), not wherever the last window was.
        let screen = CardStackController.screenUnderPointer()
        panel.begin { [weak self, weak card] response in
            MainActor.assumeIsolated {
                // The panel only leaves the screen by itself. Closing it is what lets the app step back.
                panel.close()
                card?.acting = false
                guard let self else { return }
                Task {
                    // The card stays until the copy is done, to say how it went.
                    if response == .OK, let target = panel.url, let card { await self.save(source, to: target, from: card) }
                    self.cards.busy = max(0, self.cards.busy - 1)
                }
            }
        }
        if let visible = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: (visible.midX - size.width / 2).rounded(),
                                         y: (visible.midY - size.height / 2 + visible.height * 0.12).rounded()))
        }
        AppWindows.shared.present(panel)
    }

    /// Copies off the main thread: a recording can be large, and the target can be a slow disk.
    private func save(_ source: URL, to target: URL, from card: CardModel) async {
        guard target.standardizedFileURL != source.standardizedFileURL else { return cards.flash(.saved, on: card) }
        OwnWrites.shared.insert(target)
        let problem = await Task.detached(priority: .userInitiated) { () -> String? in
            do {
                if FileManager.default.fileExists(atPath: target.path) {
                    _ = try FileManager.default.replaceItemAt(target, withItemAt: Self.tempCopy(of: source, near: target))
                } else {
                    try FileManager.default.copyItem(at: source, to: target)
                }
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
        if let problem { log.error("save as failed: \(problem, privacy: .public)") }
        cards.flash(problem == nil ? .saved : .failed("Couldn’t save"), on: card)
    }

    private nonisolated static func tempCopy(of source: URL, near target: URL) throws -> URL {
        let temp = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)-\(source.lastPathComponent)")
        OwnWrites.shared.insert(temp)
        try FileManager.default.copyItem(at: source, to: temp)
        return temp
    }

    private func reveal(_ card: CardModel) {
        guard exists(card) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([card.capture.url])
        cards.remove(card, exit: .fade)
    }

    private func annotate(_ card: CardModel) {
        guard begin(card) else { return }
        let url = card.capture.url
        if url.pathExtension.lowercased() == "pdf" { return hand(card, to: "/System/Applications/Preview.app") }
        Task {
            if await MarkupWindowController.open(url: url) {
                cards.remove(card, exit: .fade)
            } else {
                card.acting = false
                cards.flash(.failed("Couldn’t open the image"), on: card)
            }
        }
    }

    /// The tool shows only once there is text to copy.
    private func copyText(_ card: CardModel) {
        guard let found = card.recognition, found.hasText else { return }
        Clipboard.copy(text: found.text, to: pasteboard)
        cards.flash(.copiedText(lines: found.lineCount), on: card)
        VoiceOver.announce(found.lineCount == 1 ? "Copied 1 line of text" : "Copied \(found.lineCount) lines of text")
    }

    /// The one next step Apple Intelligence found in the screenshot.
    private func runInsight(_ card: CardModel) {
        switch card.insight?.action {
        case .copyCode(let text)?, .copyTable(let text)?, .copyTotal(let text)?:
            copy(text: text, on: card)
        case .addEvent(let event)?:
            if ShotFiler.addToCalendar(event) {
                cards.remove(card, exit: .fade)
            } else {
                cards.flash(.failed("Couldn’t open Calendar"), on: card)
            }
        case .fix?:
            card.showsFix.toggle()
        case nil:
            break
        }
    }

    private func copyDescription(_ card: CardModel) {
        guard let caption = card.insight?.caption else { return }
        copy(text: caption, on: card)
    }

    private func copy(text: String, on card: CardModel) {
        Clipboard.copy(text: text, to: pasteboard)
        cards.flash(.copied, on: card)
    }

    private func openLink(_ card: CardModel) {
        guard let link = card.recognition?.link else { return }
        NSWorkspace.shared.open(link)
        cards.remove(card, exit: .fade)
    }

    private func pin(_ card: CardModel) {
        guard begin(card) else { return }
        Task {
            if await PinController.shared.pin(url: card.capture.url) {
                cards.remove(card, exit: .fade)
            } else {
                card.acting = false
                cards.flash(.failed("Couldn’t pin"), on: card)
            }
        }
    }

    private func trash(_ card: CardModel) {
        guard begin(card) else { return }
        let url = card.capture.url
        // Moves to the Trash; never a permanent delete.
        // The completion handler runs on a system queue, so it hops to the main actor.
        NSWorkspace.shared.recycle([url]) { [weak self, weak card] _, error in
            Task { @MainActor in
                guard let self, let card else { return }
                if let error {
                    card.acting = false
                    self.log.error("trash failed: \(error.localizedDescription, privacy: .public)")
                    return self.cards.flash(.failed("Couldn’t move to Trash"), on: card)
                }
                Clipboard.forget(url, on: self.pasteboard)
                self.cards.remove(card, exit: .trash)
            }
        }
    }

    private func trim(_ card: CardModel) {
        guard begin(card) else { return }
        hand(card, to: "/System/Applications/QuickTime Player.app")
    }

    private func gif(_ card: CardModel) {
        guard let app = GifskiLauncher.appURL else { return cards.flash(.failed("Gifski isn’t installed"), on: card) }
        guard begin(card) else { return }
        hand(card, to: app.path)
    }

    /// A click on the thumbnail: images open in the editor, recordings play.
    private func open(_ card: CardModel) {
        switch card.capture.kind {
        case .image: annotate(card)
        case .video:
            guard exists(card) else { return }
            NSWorkspace.shared.open(card.capture.url)
            cards.remove(card, exit: .fade)
        }
    }

    /// Opens the file in another app. The card leaves once that app has it, and says so when it cannot be opened.
    private func hand(_ card: CardModel, to app: String) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let target = URL(fileURLWithPath: app)
        NSWorkspace.shared.open([card.capture.url], withApplicationAt: target, configuration: configuration) { [weak self, weak card] _, error in
            Task { @MainActor in
                guard let self, let card else { return }
                if let error {
                    card.acting = false
                    self.log.error("handing over failed: \(error.localizedDescription, privacy: .public)")
                    self.cards.flash(.failed("Couldn’t open \(target.deletingPathExtension().lastPathComponent)"), on: card)
                } else {
                    self.cards.remove(card, exit: .fade)
                }
            }
        }
    }
}
