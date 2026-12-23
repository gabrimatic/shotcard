import AppKit

extension AccessItem {
    /// Access to the Downloads folder. macOS has no call that asks for it: the prompt comes up when the
    /// folder is first listed, so allowing it is starting the watch, and the watch says how it went.
    static func downloads(_ pipeline: CapturePipeline) -> AccessItem {
        AccessItem(id: "downloads", title: "Downloads Folder",
                   reason: "To see each new capture and copy it. Your other downloads are left alone.",
                   symbol: "folder",
                   steps: ["Choose **Allow** when macOS asks.", DownloadsAccess.byHand],
                   pane: "Privacy_FilesAndFolders", resetNames: ["SystemPolicyDownloadsFolder"],
                   answer: { DownloadsAccess.answer(for: pipeline) }, prompt: { pipeline.start() })
    }
}

@MainActor
enum DownloadsAccess {
    /// What macOS has on record, without a prompt. Nil when it cannot be asked. Full Disk Access covers
    /// the folder too.
    static var onRecord: AccessAnswer? {
        if AccessProbe.answer("SystemPolicyAllFiles") == .allowed { return .allowed }
        return AccessProbe.answer("SystemPolicyDownloadsFolder")
    }

    /// The way through System Settings. macOS 27.3 keeps a list of folders for each app there, and before
    /// that each app had a switch for every folder.
    fileprivate static let byHand = AccessibilityTrust.isScoped
        ? "If it does not ask, click ⓘ beside **\(AppFacts.name)** in Files & Folders and add **Downloads**."
        : "If it does not ask, turn on **Downloads Folder** under **\(AppFacts.name)** in Files & Folders."

    /// A folder that is being watched is allowed, whatever the record says. One that was allowed since the
    /// last try is picked up here, with no restart: the permissions are read whenever an app comes forward.
    fileprivate static func answer(for pipeline: CapturePipeline) -> AccessAnswer {
        if pipeline.folder == .watching { return .allowed }
        let record = onRecord
        if pipeline.folder == .refused || pipeline.folder == .idle, record == .allowed { pipeline.start() }
        return record ?? (pipeline.folder == .refused ? .refused : .notAsked)
    }
}
