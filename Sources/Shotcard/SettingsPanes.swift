import SwiftUI

// MARK: - Capture Card

struct CardPane: View {
    @Bindable private var settings = AppSettings.shared
    private var captures = CaptureSettings.shared
    private var access = AccessCenter.shared

    var body: some View {
        SettingsForm {
            // Access that is missing has its own page. This is for when it is there and nothing arrives.
            if access.ready, let trouble = captures.trouble {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Look.text)
                            .frame(width: 20, height: 18)
                            .accessibilityHidden(true)
                        RowLabel(trouble.title, trouble.detail)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Section {
                ShotScene(corner: settings.corner, showsCard: settings.showCard)
                    .frame(height: 176)
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets())
                    .accessibilityHidden(true)
                Toggle(isOn: $settings.showCard) {
                    RowLabel("Show a card after each capture", settings.showCard ? nil : "Captures are still copied at once.")
                }
            }
            Section {
                Picker(selection: $settings.corner) {
                    ForEach(CardCorner.allCases) { Text($0.title).tag($0) }
                } label: {
                    RowLabel("Corner")
                }
                .pickerStyle(.segmented)
                Picker(selection: $settings.duration) {
                    ForEach(CardDuration.allCases) { Text($0.title).tag($0) }
                } label: {
                    RowLabel("Stay for", settings.duration == .untilDismissed ? "Swipe a card to the screen edge, or press its Close button." : "Longer while the pointer is on it.")
                }
            }
            .disabled(!settings.showCard)
            Section {
                LabeledContent {
                    PillButton(title: "Show Card") { AppDelegate.shared?.showLatest() }
                } label: {
                    RowLabel("Latest capture", "Brings back the card of your newest screenshot or recording. The clipboard stays as it is.")
                }
            }
        }
    }
}

// MARK: - Capture Setup

/// Where macOS saves captures, with the one button that sets it up. The welcome window and Settings show
/// the same row.
struct CaptureSetupRow: View {
    private var captures = CaptureSettings.shared

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 17))
                .foregroundStyle(captures.isReady ? Look.text : Look.secondary)
                .frame(width: 28, height: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("Captures in Downloads").font(Look.font(13, .medium)).foregroundStyle(Look.text)
                    Spacer(minLength: 8)
                    Group {
                        if captures.isReady {
                            HStack(spacing: 5) {
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Look.accent)
                                Text("Ready").font(Look.font(12)).foregroundStyle(Look.text)
                            }
                            .fixedSize()
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Captures in Downloads ready")
                        } else {
                            PillButton(title: "Set Up", prominent: true) { captures.setUp() }
                        }
                    }
                    .frame(height: 26)
                    .transition(.opacity)
                }
                Text(captures.line)
                    .font(Look.font(12))
                    .foregroundStyle(Look.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 12)
        .animation(Look.settle, value: captures.now)
        .accessibilityElement(children: .contain)
        .onAppear { captures.refresh() }
    }
}

struct SetupPane: View {
    private var captures = CaptureSettings.shared

    var body: some View {
        let now = captures.now
        SettingsForm {
            Section {
                CaptureSetupRow()
            }
            Section {
                state("Screenshots", target: now.screenshotTarget, folder: now.screenshotFolder)
                state("Screen recordings", target: now.recordingTarget, folder: now.recordingFolder)
                row("Floating thumbnail", value: now.thumbnailOn ? "On" : "Off", fine: !now.thumbnailOn)
            } header: {
                Text("What macOS does with them now").groupTitle()
            } footer: {
                Text("Capturing stays with macOS: Shift-Command-3, 4 and 5 work as always. To save somewhere else later, press Shift-Command-5 and choose Options, then Save to. Shotcard only sees what reaches Downloads.")
                    .footnote()
            }
        }
    }

    private func state(_ what: String, target: String, folder: String?) -> some View {
        let saves = target == "file", name = saves ? CaptureSetup.folderName(folder) : target.capitalized
        return row(what, value: name, fine: saves && CaptureSetup.normalize(folder) == CaptureSetup.normalize(captures.folder.path))
    }

    private func row(_ title: String, value: String, fine: Bool) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                Text(value).foregroundStyle(fine ? Look.secondary : Look.text)
                Image(systemName: fine ? "checkmark" : "exclamationmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(fine ? Look.accent : Look.text)
                    .accessibilityLabel(fine ? "as needed" : "needs a change")
            }
        } label: {
            Text(title)
        }
    }
}

// MARK: - Text & Names

struct ReadingPane: View {
    @Bindable private var settings = AppSettings.shared

    /// The look needs a card to show what it found, and the text that Vision read first.
    private var canLook: Bool { settings.showCard && settings.recognizeText }
    private var modelIsHere: Bool { if #available(macOS 27.0, *) { ShotReader.canRead } else { false } }

    var body: some View {
        SettingsForm {
            Section {
                Toggle(isOn: $settings.recognizeText) {
                    RowLabel("Find text and QR codes", "A card offers Copy Text and Open Link, and text can be selected on a pinned screenshot.")
                }
            }
            Section {
                Toggle(isOn: $settings.readShots) {
                    RowLabel("Look at screenshots with Apple Intelligence", "A card offers the next step: Copy Code, Copy Table, the total of a receipt, Add to Calendar, or the fix for an error.")
                }
                .disabled(!canLook)
                Toggle(isOn: $settings.nameShots) {
                    RowLabel("Name screenshots by what they show", "The date stays in the name, and a name you chose is never changed. Spotlight finds them by their description too.")
                }
                .disabled(!canLook || !settings.readShots)
            } footer: {
                Text(note).footnote()
            }
        }
    }

    private var note: String {
        if !settings.showCard { return "This needs Show a card after each capture, in Capture Card." }
        if !settings.recognizeText { return "This needs Find text and QR codes." }
        if !modelIsHere { return "The model is not available on this Mac right now. It needs macOS 27 and Apple Intelligence turned on in System Settings." }
        return "Everything is read on this Mac. Nothing leaves it."
    }
}

// MARK: - Annotate & Pin

struct MarkupPane: View {
    var body: some View {
        SettingsForm {
            Section {
                keys([("Select, move and reshape a mark", "V"), ("Arrow", "A"), ("Box", "R"), ("Highlight", "H"), ("Text", "T"),
                      ("Redact, nothing underneath is kept", "B"), ("Crop", "C"), ("Small, medium, large", "1 2 3"), ("Straight arrows and square boxes, held", "⇧"),
                      ("Remove the selected mark", "⌫"), ("Move it a point at a time, or ten with Shift", "← → ↑ ↓"), ("Undo", "⌘ Z"), ("Save and copy", "⌘ S")])
            } header: {
                Text("While you annotate").groupTitle()
            } footer: {
                Text("Click a screenshot on its card to annotate it. A click on a mark selects it, whatever the tool.").footnote()
            }
            Section {
                words([("Move it", "Drag it"), ("Resize it", "Pinch, or drag an edge"), ("Make it see-through", "Scroll with two fingers"), ("Select its text", "Drag over the text")])
                keys([("Copy the picture or the selected text", "⌘ C"), ("Close it", "esc")])
            } header: {
                Text("On a pinned screenshot").groupTitle()
            }
        }
    }

    private func keys(_ rows: [(String, String)]) -> some View {
        ForEach(rows, id: \.0) { what, key in LabeledContent { KeyCaps(keys: key) } label: { Text(what) } }
    }

    private func words(_ rows: [(String, String)]) -> some View {
        ForEach(rows, id: \.0) { what, how in LabeledContent { Text(how).foregroundStyle(Look.secondary) } label: { Text(what) } }
    }
}

/// Keys drawn as caps, for a list of shortcuts.
struct KeyCaps: View {
    let keys: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.split(separator: " ").enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Look.text)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 24, minHeight: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Look.fill))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Look.hairline, lineWidth: 1))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Shortcuts & Focus

struct ShortcutsPane: View {
    private static let actions: [(symbol: String, title: String)] = [
        ("doc.on.doc", "Copy Latest Capture"), ("text.viewfinder", "Copy Text from Image"), ("pin", "Pin Latest Screenshot"),
        ("pause.circle", "Pause Shotcard"), ("play.circle", "Resume Shotcard"), ("switch.2", "Toggle Shotcard"),
    ]

    var body: some View {
        SettingsForm {
            Section {
                ForEach(Self.actions, id: \.title) { action in
                    Label { Text(action.title) } icon: {
                        Image(systemName: action.symbol).foregroundStyle(Look.secondary).accessibilityHidden(true)
                    }
                }
                LabeledContent("Use them in the Shortcuts app") { PillButton(title: "Open Shortcuts") { Self.open(app: "com.apple.shortcuts") } }
            } header: {
                Text("Shortcuts").groupTitle()
            } footer: {
                Text("They are in Spotlight and Siri too. Copy Text from Image works on any picture you pass it.").footnote()
            }
            Section {
                LabeledContent {
                    PillButton(title: "Open Focus") { Self.open("x-apple.systempreferences:com.apple.Focus-Settings.extension") }
                } label: {
                    RowLabel("Focus filter", "Pauses Shotcard while a Focus is on, for example while you present.")
                }
                LabeledContent {
                    PillButton(title: "Open Menu Bar") { MenuBarPresence.openSystemSettings() }
                } label: {
                    RowLabel("Control Center", "Open Control Center, choose Edit Controls and add Shotcard.")
                }
            } header: {
                Text("Focus and Control Center").groupTitle()
            } footer: {
                Text("macOS runs these only for apps signed by a registered developer team, so in this build they may do nothing.").footnote()
            }
        }
    }

    private static func open(app bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private static func open(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}

// MARK: - General

struct GeneralPane: View {
    @Bindable private var settings = AppSettings.shared
    private var presence = MenuBarPresence.shared

    var body: some View {
        SettingsForm {
            if presence.needsNote, !settings.menuBarNoteDismissed {
                Section { iconNote }
            }
            Section {
                Toggle(isOn: $settings.paused) {
                    RowLabel("Pause Shotcard", settings.focusPaused ? "A Focus filter is pausing Shotcard right now." : "Captures are saved as usual, but not copied and shown.")
                }
            }
            Section {
                LoginItemRow()
                Toggle(isOn: $settings.showMenuBarIcon) {
                    RowLabel("Show menu bar icon", settings.showMenuBarIcon ? nil : "Open Shotcard again from Spotlight or Finder to come back here.")
                }
                Toggle(isOn: $settings.haptics) {
                    RowLabel("Trackpad feedback", "A light tap when a swipe is far enough to send a card away, and when a pin is as clear or as solid as it gets.")
                }
            }
        }
        .animation(Look.settle, value: settings.menuBarNoteDismissed)
    }

    /// A quiet note, not a warning: the icon is off on purpose for many people, and Settings is the way in.
    private var iconNote: some View {
        LabeledContent {
            HStack(spacing: 8) {
                PillButton(title: "Open Menu Bar") { MenuBarPresence.openSystemSettings() }
                PillButton(title: "Hide Note") { settings.menuBarNoteDismissed = true }
            }
        } label: {
            RowLabel("macOS is not showing the menu bar icon", "Allow Shotcard under Menu Bar in System Settings, or leave it: captures are copied either way.")
        }
    }
}
