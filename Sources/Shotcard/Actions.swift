import AppKit
import SwiftUI
import UniformTypeIdentifiers
import os

/// What each card button does.
@MainActor
final class CardActions {
    let cards: CardStackController
    let pasteboard: NSPasteboard
    private let log = Logger(subsystem: "info.gabrimatic.shotcard", category: "actions")

    init(cards: CardStackController, pasteboard: NSPasteboard = .general) {
        self.cards = cards
        self.pasteboard = pasteboard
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
        h.open = { [weak self] in self?.open($0) }
        h.close = { [weak self] in self?.cards.remove($0, exit: .fade) }
        h.dragSource = { [weak self] card in
            AnyView(DragSourceRepresentable(
                url: card.capture.url, isImage: card.capture.kind == .image, image: card.capture.thumbnail,
                edgeSign: self?.cards.stack.corner.edgeSign ?? 1,
                // While a confirmation shows on the card, a second click (a double click on Copy) is not
                // a wish to open the editor.
                onClick: { if card.feedback == nil { self?.open(card) } },
                onDragStarted: { self?.cards.busy += 1 },
                onDragEnded: { dropped, pastEdge in
                    guard let self else { return }
                    self.cards.busy = max(0, self.cards.busy - 1)
                    if dropped { self.cards.remove(card, exit: .dropped) }
                    else if pastEdge { self.cards.remove(card, exit: .swipe) }
                }))
        }
        cards.handlers = h
        cards.reloadHandlers()
    }

    /// False, with a message on the card, when the file is gone.
    private func exists(_ card: CardModel) -> Bool {
        if FileManager.default.fileExists(atPath: card.capture.url.path) { return true }
        cards.flash(CardFeedback(symbol: "questionmark.folder", text: "File moved or deleted", isError: true), on: card)
        return false
    }

    func copy(_ card: CardModel) {
        guard exists(card) else { return }
        if Clipboard.copy(card.capture.url, kind: card.capture.kind, to: pasteboard) {
            cards.flash(.copied, on: card)
        } else {
            cards.flash(CardFeedback(symbol: "exclamationmark.triangle", text: "Couldn’t copy", isError: true), on: card)
        }
    }

    func saveAs(_ card: CardModel) {
        guard exists(card) else { return }
        let source = card.capture.url
        let panel = NSSavePanel()
        panel.nameFieldStringValue = source.lastPathComponent
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if let type = UTType(filenameExtension: source.pathExtension) { panel.allowedContentTypes = [type] }
        cards.busy += 1
        NSApp.activate()
        // On the display the card is on (the pointer is on the card), not wherever the last window was.
        let screen = CardStackController.screenUnderPointer()
        defer {
            if let visible = screen?.visibleFrame {
                let size = panel.frame.size
                panel.setFrameOrigin(NSPoint(x: (visible.midX - size.width / 2).rounded(),
                                             y: (visible.midY - size.height / 2 + visible.height * 0.12).rounded()))
            }
        }
        panel.begin { [weak self, weak card] response in
            MainActor.assumeIsolated {
                guard let self else { return }
                defer { self.cards.busy = max(0, self.cards.busy - 1) }
                guard response == .OK, let target = panel.url, let card else { return }
                OwnWrites.shared.insert(target)
                do {
                    if target.standardizedFileURL != source.standardizedFileURL {
                        if FileManager.default.fileExists(atPath: target.path) {
                            _ = try FileManager.default.replaceItemAt(target, withItemAt: Self.tempCopy(of: source, near: target))
                        } else {
                            try FileManager.default.copyItem(at: source, to: target)
                        }
                    }
                    self.cards.flash(.saved, on: card)
                } catch {
                    self.log.error("save as failed: \(error.localizedDescription, privacy: .public)")
                    self.cards.flash(CardFeedback(symbol: "exclamationmark.triangle", text: "Couldn’t save", isError: true), on: card)
                }
            }
        }
    }

    private static func tempCopy(of source: URL, near target: URL) throws -> URL {
        let temp = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)-\(source.lastPathComponent)")
        OwnWrites.shared.insert(temp)
        try FileManager.default.copyItem(at: source, to: temp)
        return temp
    }

    func reveal(_ card: CardModel) {
        guard exists(card) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([card.capture.url])
        cards.remove(card, exit: .fade)
    }

    func annotate(_ card: CardModel) {
        guard exists(card) else { return }
        let url = card.capture.url
        if url.pathExtension.lowercased() == "pdf" {
            openWith(url, app: "/System/Applications/Preview.app")
        } else if MarkupWindowController.open(url: url) == nil {
            cards.flash(CardFeedback(symbol: "exclamationmark.triangle", text: "Couldn’t open the image", isError: true), on: card)
            return
        }
        cards.remove(card, exit: .fade)
    }

    func copyText(_ card: CardModel) {
        guard exists(card) else { return }
        let finish: (Recognition) -> Void = { [weak self, weak card] result in
            guard let self, let card else { return }
            if result.hasText {
                Clipboard.copy(text: result.text, to: self.pasteboard)
                self.cards.flash(.copiedText(lines: result.lineCount), on: card)
                VoiceOver.announce("Copied \(result.lineCount) lines of text")
            } else {
                self.cards.flash(.noText, on: card)
            }
        }
        if let recognition = card.recognition {
            finish(recognition)
            return
        }
        let url = card.capture.url
        cards.flash(CardFeedback(symbol: "text.viewfinder", text: "Reading text…"), on: card, seconds: 30)
        Task { [weak card] in
            let result = await Task.detached(priority: .userInitiated) { await TextRecognizer.recognize(url: url) }.value
            card?.recognition = result
            finish(result)
        }
    }

    /// The one next step Apple Intelligence found in the screenshot.
    func runInsight(_ card: CardModel) {
        switch card.insight?.action {
        case .copyCode(let text)?, .copyTable(let text)?, .copyTotal(let text)?:
            copy(text: text, on: card)
        case .addEvent(let event)?:
            if ShotFiler.addToCalendar(event) {
                cards.remove(card, exit: .fade)
            } else {
                cards.flash(CardFeedback(symbol: "exclamationmark.triangle", text: "Couldn’t open Calendar", isError: true), on: card)
            }
        case .fix?:
            card.showsFix.toggle()
        case nil:
            break
        }
    }

    func copyDescription(_ card: CardModel) {
        guard let caption = card.insight?.caption else { return }
        copy(text: caption, on: card)
    }

    private func copy(text: String, on card: CardModel) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        cards.flash(.copied, on: card)
    }

    func openLink(_ card: CardModel) {
        guard let link = card.recognition?.link else { return }
        NSWorkspace.shared.open(link)
        cards.remove(card, exit: .fade)
    }

    func pin(_ card: CardModel) {
        guard exists(card) else { return }
        if PinController.shared.pin(url: card.capture.url) != nil {
            cards.remove(card, exit: .fade)
        } else {
            cards.flash(CardFeedback(symbol: "exclamationmark.triangle", text: "Couldn’t pin", isError: true), on: card)
        }
    }

    func trash(_ card: CardModel) {
        guard exists(card) else { return }
        let url = card.capture.url
        // Moves to the Trash; never a permanent delete.
        // The completion handler runs on a system queue, so it hops to the main actor.
        NSWorkspace.shared.recycle([url]) { [weak self, weak card] _, error in
            Task { @MainActor in
                guard let self, let card else { return }
                if let error {
                    self.log.error("trash failed: \(error.localizedDescription, privacy: .public)")
                    self.cards.flash(CardFeedback(symbol: "exclamationmark.triangle", text: "Couldn’t move to Trash", isError: true), on: card)
                    return
                }
                Clipboard.forget(url, on: self.pasteboard)
                self.cards.remove(card, exit: .trash)
            }
        }
    }

    func trim(_ card: CardModel) {
        guard exists(card) else { return }
        openWith(card.capture.url, app: "/System/Applications/QuickTime Player.app")
        cards.remove(card, exit: .fade)
    }

    func gif(_ card: CardModel) {
        guard exists(card) else { return }
        if GifskiLauncher.open(card.capture.url) {
            cards.remove(card, exit: .fade)
        } else {
            cards.flash(CardFeedback(symbol: "exclamationmark.triangle", text: "Gifski isn’t installed", isError: true), on: card)
        }
    }

    /// A click on the thumbnail: images open in the editor, recordings play.
    func open(_ card: CardModel) {
        guard exists(card) else { return }
        switch card.capture.kind {
        case .image: annotate(card)
        case .video:
            NSWorkspace.shared.open(card.capture.url)
            cards.remove(card, exit: .fade)
        }
    }

    private func openWith(_ url: URL, app: String) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: app), configuration: config)
    }
}
