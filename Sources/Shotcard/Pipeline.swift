import AppKit

/// From a new file in the watched folder to the clipboard and a card.
@MainActor
final class CapturePipeline {
    let cards: CardStackController
    private let settings = AppSettings.shared
    private let pasteboard = NSPasteboard.general
    private let watcher: FolderWatcher
    /// Where the watch on Downloads stands.
    private(set) var folder = FolderStatus.idle
    var onFolderChange: (() -> Void)?
    /// Captures are numbered as they arrive. A recording that takes seconds to become readable never
    /// replaces a newer screenshot on the clipboard.
    private var arrivals = 0
    private var lastCopied = 0
    /// The newest capture that was handled, under the name it has now.
    private var lastHandled: URL?
    private let log = AppFacts.log("pipeline")

    init(folder: URL, cards: CardStackController) {
        self.cards = cards
        let entries = AsyncStream.makeStream(of: URL.self), states = AsyncStream.makeStream(of: FolderStatus.self)
        watcher = FolderWatcher(folder: folder, onNewEntry: { entries.continuation.yield($0) }, onStatus: { states.continuation.yield($0) })
        Task { [weak self] in for await url in entries.stream { self?.candidateAppeared(url) } }
        Task { [weak self] in
            for await state in states.stream {
                guard let self, self.folder != state else { continue }
                self.folder = state
                self.onFolderChange?()
            }
        }
    }

    /// Starts the watch, or tries again after a refusal. The first start is where macOS asks for access.
    func start() { watcher.start() }

    private func candidateAppeared(_ url: URL) {
        guard !url.lastPathComponent.hasPrefix("."), CaptureMatcher.extensionKind(url) != nil, !settings.effectivelyPaused else { return }
        arrivals += 1
        let number = arrivals
        Task { await process(url, number: number) }
    }

    /// Waits for the file to finish writing, checks it really is a capture, then copies it and
    /// shows its card. The heavy reading runs off the main thread.
    private func process(_ url: URL, number: Int) async {
        let isVideo = CaptureMatcher.extensionKind(url) == .video
        let stable = await Task.detached(priority: .userInitiated) {
            await CaptureLoader.waitUntilStable(url, timeout: isVideo ? 30 : 4)
        }.value
        guard stable else {
            log.info("gave up waiting for \(url.lastPathComponent, privacy: .private)")
            return
        }
        guard let kind = await Task.detached(operation: { CaptureMatcher.kind(of: url) }).value else {
            log.debug("ignored \(url.lastPathComponent, privacy: .private)")
            return
        }
        // A rename or Duplicate of a capture handled a moment ago is the same capture.
        guard await Task.detached(operation: { CaptureLedger.shared.claim(url) }).value else {
            log.info("skipped \(url.lastPathComponent, privacy: .private): same capture as one just handled")
            return
        }
        guard let (capture, payload) = await read(url, kind: kind) else {
            log.error("unreadable image \(url.lastPathComponent, privacy: .private)")
            return
        }
        guard !settings.effectivelyPaused else { return }
        if number > lastCopied { lastHandled = url }
        var copied = false
        if number > lastCopied {
            copied = payload.map { Clipboard.copy($0, to: pasteboard) } ?? false
            lastCopied = number
            log.info("captured \(url.lastPathComponent, privacy: .private) copied=\(copied, privacy: .public) preview=\(capture.thumbnail != nil, privacy: .public)")
        } else {
            log.info("captured \(url.lastPathComponent, privacy: .private) after a newer capture, clipboard left alone")
        }
        let failed = number == lastCopied && !copied
        // With cards off, a copy that failed still shows one: nobody should paste an old picture unaware.
        guard settings.showCard || failed else { return }
        let card = cards.present(capture, copied: number == lastCopied ? copied : nil)
        readContents(of: card)
    }

    /// The picture for the card and what goes on the clipboard, both read off the main thread.
    private func read(_ url: URL, kind: CaptureKind) async -> (Capture, Clipboard.Payload?)? {
        switch kind {
        case .image:
            return await Task.detached(priority: .userInitiated) {
                CaptureLoader.loadImage(url).map { ($0.0, Clipboard.payload(for: url, kind: .image, data: $0.1)) }
            }.value
        case .video:
            return (await CaptureLoader.loadVideoWhenReadable(url), Clipboard.Payload(url: url))
        }
    }

    // MARK: Bringing a card back

    enum LatestError: Error { case none, unreadable }
    private var fetching = false

    /// Shows the card of the newest capture in the folder once more, with all its actions. The clipboard
    /// stays as it is.
    func showLatest() async throws(LatestError) {
        // Two quick clicks in the menu are one wish.
        guard !fetching else { return }
        fetching = true
        defer { fetching = false }
        let folder = watcher.folder, last = lastHandled
        guard let url = await Task.detached(priority: .userInitiated, operation: { CaptureMatcher.latest(in: folder, or: last) }).value,
              let kind = CaptureMatcher.extensionKind(url) else { throw .none }
        if cards.bringForward(url) { return }
        guard let (capture, _) = await read(url, kind: kind) else { throw .unreadable }
        readContents(of: cards.present(capture, copied: nil))
    }

    // MARK: Reading what is on it

    /// A PDF capture has no pixels for Vision or the model to read.
    private func readContents(of card: CardModel) {
        guard card.capture.kind == .image, settings.recognizeText, card.capture.url.pathExtension.lowercased() != "pdf" else { return }
        recognize(card)
    }

    /// Runs Vision on a card's image in the background; the card offers Copy Text once done.
    private func recognize(_ card: CardModel) {
        let url = card.capture.url
        // From before anything reads the picture: what is learned from it counts only while the file is still this one.
        let written = Self.written(url)
        Task { [weak self, weak card] in
            let result = await Task.detached(priority: .utility) { await TextRecognizer.recognize(url: url) }.value
            card?.recognition = result
            if let self, let card { self.queueLook(at: card, recognition: result, written: written) }
        }
    }

    /// The last look in line, and how many are waiting. The model takes one screenshot at a time.
    private var lookTurn: Task<Void, Never>?
    private var looksWaiting = 0

    /// Puts a card in line for the model. A waiting look holds the file's path and its text, never the
    /// picture. When its turn comes with others still waiting behind it and its card has already left,
    /// it is skipped: after a burst of captures the model does not work through screenshots nobody is
    /// looking at.
    private func queueLook(at card: CardModel, recognition: Recognition, written: Date?) {
        guard #available(macOS 27.0, *), let written, settings.readShots, ShotReader.canRead else { return }
        card.looking = true
        let url = card.capture.url
        let previous = lookTurn
        looksWaiting += 1
        lookTurn = Task { [weak self, weak card] in
            await previous?.value
            guard let self else { return }
            self.looksWaiting -= 1
            let gone = card == nil || card?.exit != CardExit.none || self.cards.stack.card(card?.id) == nil
            if gone && self.looksWaiting > 0 {
                card?.looking = false
                return
            }
            await self.look(at: card, url: url, recognition: recognition, written: written)
        }
    }

    /// Lets the on-device model look at the screenshot, then files it under what it shows. The card
    /// is usable all along: the name and the next step arrive when they are ready. A screenshot whose
    /// card has left still gets its description for Spotlight.
    private func look(at card: CardModel?, url queued: URL, recognition: Recognition, written: Date) async {
        defer { card?.looking = false }
        guard #available(macOS 27.0, *), settings.readShots, ShotReader.canRead else { return }
        let source = card?.capture.url ?? queued
        guard Self.written(source) == written,
              let insight = await ShotReader.read(url: source, recognition: recognition) else { return }
        var url = card?.capture.url ?? source
        // Saved over in the meantime, with something redacted perhaps: what was read is no longer what is there.
        guard Self.written(url) == written else { return }
        card?.insight = insight
        // A card that left the stack handed its path to a pin, an editor or Finder, and a card being
        // dragged holds it too: the file stays where they expect it. A card on its way out counts as
        // gone from the moment it is told to leave (its exit is set at once, the stack follows a moment later).
        if let card, settings.nameShots, cards.busy == 0, card.exit == .none, cards.stack.card(card.id) != nil,
           let renamed = ShotFiler.rename(url, to: insight.name) {
            Clipboard.fileMoved(from: url, to: renamed, on: pasteboard)
            card.capture.url = renamed
            if lastHandled == url { lastHandled = renamed }
            url = renamed
        }
        ShotFiler.describe(url, insight.caption)
    }

    /// When the picture itself was last written. A rename leaves it alone. Nil when the file is gone.
    private static func written(_ url: URL) -> Date? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return try? fresh.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
