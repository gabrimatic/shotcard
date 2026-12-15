import AppKit
import os

/// From a new file in the watched folder to the clipboard and a card.
@MainActor
final class CapturePipeline {
    let folder: URL
    let pasteboard: NSPasteboard
    let cards: CardStackController
    var isPaused: () -> Bool = { AppSettings.shared.effectivelyPaused }
    var showsCard: () -> Bool = { AppSettings.shared.showCard }
    var recognizes: () -> Bool = { AppSettings.shared.recognizeText }
    /// Problem reported by the watcher, or nil when the folder is readable.
    private(set) var folderProblem: String?
    var onFolderProblemChange: ((String?) -> Void)?
    /// Every capture handled, newest last.
    private(set) var handled: [URL] = []
    var onHandled: ((URL) -> Void)?

    private var watcher: FolderWatcher?
    private let log = Logger(subsystem: "info.gabrimatic.shotcard", category: "pipeline")

    init(folder: URL, pasteboard: NSPasteboard = .general, cards: CardStackController) {
        self.folder = folder
        self.pasteboard = pasteboard
        self.cards = cards
    }

    /// True once the watcher runs. The first start is where macOS asks for access to the folder.
    var isRunning: Bool { watcher != nil }

    func start(retryDelay: TimeInterval = 5) {
        guard watcher == nil else { return }
        let watcher = FolderWatcher(folder: folder, retryDelay: retryDelay, onNewEntry: { [weak self] url in
            Task { @MainActor in self?.candidateAppeared(url) }
        }, onStatus: { [weak self] problem in
            Task { @MainActor in
                guard let self else { return }
                self.folderProblem = problem
                self.onFolderProblemChange?(problem)
            }
        })
        self.watcher = watcher
        watcher.start()
    }

    func stop() {
        watcher?.stop()
        watcher = nil
    }

    func candidateAppeared(_ url: URL) {
        guard !url.lastPathComponent.hasPrefix("."), CaptureMatcher.extensionKind(url) != nil, !isPaused() else { return }
        Task { await process(url) }
    }

    /// Waits for the file to finish writing, checks it really is a capture, then copies it and
    /// shows its card. The heavy reading runs off the main thread.
    func process(_ url: URL) async {
        let isVideo = CaptureMatcher.extensionKind(url) == .video
        let stable = await Task.detached(priority: .userInitiated) {
            await CaptureLoader.waitUntilStable(url, timeout: isVideo ? 30 : 4)
        }.value
        guard stable else {
            log.info("gave up waiting for \(url.lastPathComponent, privacy: .public)")
            return
        }
        guard let kind = await Task.detached(operation: { CaptureMatcher.kind(of: url) }).value else {
            log.debug("ignored \(url.lastPathComponent, privacy: .public)")
            return
        }
        // A rename or Duplicate of a capture handled a moment ago is the same capture.
        guard await Task.detached(operation: { CaptureLedger.shared.claim(url) }).value else {
            log.info("skipped \(url.lastPathComponent, privacy: .public): same capture as one just handled")
            return
        }
        let capture: Capture
        var data: Data?
        switch kind {
        case .image:
            guard let loaded = await Task.detached(priority: .userInitiated, operation: { CaptureLoader.loadImage(url) }).value else {
                log.error("unreadable image \(url.lastPathComponent, privacy: .public)")
                return
            }
            capture = loaded.0
            data = loaded.1
        case .video:
            capture = await CaptureLoader.loadVideoWhenReadable(url)
        }
        guard !isPaused() else { return }
        let ok = Clipboard.copy(url, kind: kind, imageData: data, to: pasteboard)
        data = nil
        log.info("captured \(url.lastPathComponent, privacy: .public) copied=\(ok, privacy: .public) preview=\(capture.thumbnail != nil, privacy: .public)")
        handled.append(url)
        onHandled?(url)
        guard showsCard() else { return }
        let card = cards.present(capture)
        // A PDF capture has no pixels for Vision or the model to read.
        if kind == .image && recognizes() && url.pathExtension.lowercased() != "pdf" {
            recognize(card)
        }
    }

    /// Runs Vision on a card's image in the background; the card offers Copy Text once done.
    func recognize(_ card: CardModel) {
        let url = card.capture.url
        Task { [weak self, weak card] in
            let result = await Task.detached(priority: .utility) { await TextRecognizer.recognize(url: url) }.value
            card?.recognition = result
            if let self, let card { await self.look(at: card, recognition: result) }
        }
    }

    /// Lets the on-device model look at the screenshot, then files it under what it shows. The card
    /// is usable all along: the name and the next step arrive when they are ready.
    private func look(at card: CardModel, recognition: Recognition) async {
        guard #available(macOS 27.0, *), AppSettings.shared.readShots, ShotReader.canRead else { return }
        card.looking = true
        let found = await ShotReader.read(url: card.capture.url, recognition: recognition)
        card.looking = false
        guard let insight = found else { return }
        card.insight = insight
        var url = card.capture.url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        // A card that left the stack handed its path to a pin, an editor or Finder, and a card being
        // dragged holds it too: the file stays where they expect it. A card on its way out counts as
        // gone from the moment it is told to leave (its exit is set at once, the stack follows a moment later).
        if AppSettings.shared.nameShots, cards.busy == 0, card.exit == .none, cards.stack.card(card.id) != nil,
           let renamed = ShotFiler.rename(url, to: insight.name) {
            Clipboard.fileMoved(from: url, to: renamed, on: pasteboard)
            card.capture.url = renamed
            if let index = handled.lastIndex(of: url) { handled[index] = renamed }
            url = renamed
        }
        ShotFiler.describe(url, insight.caption)
    }
}
