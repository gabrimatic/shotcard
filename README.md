# Shotcard

[![Release](https://img.shields.io/github/v/release/gabrimatic/shotcard.svg)](https://github.com/gabrimatic/shotcard/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Platform: macOS 26+](https://img.shields.io/badge/platform-macOS_26+-lightgrey.svg)]()
[![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-native-blue.svg)]()
[![Swift 6](https://img.shields.io/badge/Swift-6-orange.svg)]()

**Every screenshot and screen recording lands on your clipboard the moment macOS saves it, and a Liquid Glass card gives you quick actions for it.**

Shotcard is a menu bar app for anyone who takes screenshots all day on a Mac. Capturing stays with macOS: Shift-Command-3, 4 and 5, window capture and screen recording work as always. Shotcard copies each new capture and springs a card in from the corner of the screen, so you can copy, save, pin, annotate, read or drag it. Everything runs on your Mac, with no network, no account and no telemetry.

[Website](https://gabrimatic.github.io/shotcard/) · [Download](https://github.com/gabrimatic/shotcard/releases/latest) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

<p align="center">
  <img src="assets/hero.png" width="860" alt="A screenshot on a Mac with the Shotcard card in the corner, the card with its Copy, Save As and tool buttons, and a card offering Copy Table">
</p>

## Install

One line. It downloads the latest release, checks its SHA-256 against `SHA256SUMS.txt`, installs to `/Applications` and opens Shotcard:

```bash
curl -fsSL https://raw.githubusercontent.com/gabrimatic/shotcard/main/install.sh | bash
```

To read it first: [install.sh](install.sh). Options: `--no-open`, `SHOTCARD_VERSION=1.0.0`, `SHOTCARD_INSTALL_DIR=$HOME/Applications`.

Or download `Shotcard-<version>.dmg` (or the `.zip`) from [Releases](https://github.com/gabrimatic/shotcard/releases/latest) and drag Shotcard to Applications.

### First Open

Shotcard is free and open source. Releases are signed with the project's own certificate, not notarized by Apple, so macOS blocks the first open of a copy you downloaded in a browser. `install.sh` does not hit this.

1. Open Shotcard. macOS says it cannot verify the app. Choose **Done**.
2. Open **System Settings > Privacy & Security** and scroll to **Security**.
3. Next to the note that Shotcard was blocked, click **Open Anyway** and confirm.

You do this once per download. Every release from 1.1.0 on carries the same signature, so macOS knows an update as the same app and keeps its permission. Coming from 1.0.x, allow Downloads once more: Settings > Permissions shows how.

## What It Does

<p align="center">
  <img src="assets/demo.gif" width="760" alt="Taking a screenshot with Shift-Command-4, the card springing in, pasting the picture into a document, then drawing an arrow in the annotate editor and saving">
</p>

- **Copies every capture at once.** Screenshots go on the clipboard as PNG data plus the file, so they paste into chat apps, editors and Finder. Recordings go on as the file. The card says Copied, or that the copy failed.
- **Shows a card** that springs in from a bottom corner, on the display under the pointer. It stays while the pointer is on it and leaves after 4, 6, 10 or 20 seconds, or only when you dismiss it. Settings > Capture Card sets the time and the corner, or turns the card off.
  - Point at it for **Copy**, **Save As…**, **Pin**, **Show in Finder**, **Annotate**, **Copy Text**, **Move to Trash** and **Close**. Each icon shows its name the moment the pointer is on it. A right click has all of it by name.
  - Drag it into any app or Finder. It carries a file promise, the file itself and, for a PNG screenshot, the picture.
  - Click a screenshot to annotate it. Click a recording to play it.
  - Swipe it toward the screen edge with two fingers to dismiss it. It follows your fingers, and a light tap marks the point where letting go dismisses it.
- **Stacks quick captures.** Up to four in a row form a stack, newest in front. Point at it to fan it out. A right click closes all of them at once.
- **Show Latest Capture.** A card that left comes back from the menu, with everything it offers.
- **Copy Text.** Apple's Vision framework reads the text in each screenshot on your Mac. When it finds text, the card offers Copy Text. A QR code with a web link offers Open Link.
- **Looks at every screenshot.** On macOS 27, the Apple Intelligence model on your Mac looks at each one, picture and text, so you do nothing:
  - The file gets a real name, like `REWE Receipt 2026-10-31 at 18.03.00.png`. The date stays, and a name you chose is never changed.
  - Spotlight finds it by what it shows, through a description saved with the file. Copy Description hands you that sentence as alt text.
  - The card offers the next step: **Copy Code** without line numbers, **Copy Table** with real rows for a spreadsheet, **Copy 9,87 EUR** from a receipt, **Add to Calendar** from an invitation, or **See Fix** for an error.
- **Pin.** A pinned screenshot floats above every window in a glass frame. Drag it, resize it from its edges or with a pinch, and scroll with two fingers to make it see-through, down to 20%. Live Text works on it: select text, click links and dates, look up or translate.
- **Annotate.** A built-in editor with arrows, boxes, highlights, text, redaction and crop, in three colors and three sizes.
  - Every mark stays editable until you save. Click one to select it, then drag it, pull its handles, change its color or size, or press Delete. Double-click a text to type it again.
  - Redaction is an opaque fill and keeps nothing of the pixels underneath. Hold Shift for straight arrows and square boxes.
  - One key per tool: V, A, R, H, T, B and C. Settings > Annotate & Pin lists every key.
  - Save writes over the original at its full Retina resolution and copies the result. Open in Preview hands it to the system Markup tools.
- **Recordings** show a poster frame and their duration. They offer Copy File, Save As…, Trim in QuickTime Player and, when [Gifski](https://gif.ski) is installed, Convert to GIF.
- **Shortcuts, Siri and Spotlight.** Copy Latest Capture, Copy Text from Image (works on any image), Pin Latest Screenshot, Pause Shotcard, Resume Shotcard and Toggle Shotcard.
- **Focus filter.** Pause Shotcard during a chosen Focus, for example while presenting.
- **Control Center control.** Pause or resume Shotcard from Control Center.
- **Runs with or without its menu bar icon.** The menu shows Shotcard's state, Show Latest Capture, Open Downloads, Pause Shotcard, Settings…, About Shotcard and Quit Shotcard. Turn the icon off in Settings > General and everything stays in Settings. macOS also decides which apps may show one, under System Settings > Menu Bar > Allow in the Menu Bar. Either way, captures are copied as usual, and opening Shotcard from Finder or Spotlight shows Settings.
- **Behaves like a Mac app.** While Settings, the editor or another Shotcard window is open, Shotcard has a Dock icon, a menu bar and a place in Command-Tab. Close the window and it goes back to the menu bar. Cards and pins never take the focus from the app you are in.
- **Accessible.** It follows Reduce Motion, Reduce Transparency, Increase Contrast and VoiceOver. In Low Power Mode, or when the Mac runs hot, cards fade instead of springing.

<p align="center">
  <img src="assets/card.png" width="420" alt="The capture card with its Copy and Save As buttons, its close and pin buttons and its row of tool buttons">
  <img src="assets/stack.png" width="420" alt="Three captures stacked, the newest in front, with a badge showing 3">
</p>
<p align="center">
  <img src="assets/annotate.png" width="420" alt="The annotate editor with an arrow, a box, a highlight, a text label and a redacted block">
  <img src="assets/next-step.png" width="420" alt="A card holding a screenshot of a trip budget, named Lisbon Trip Budget, with a Copy Table button">
</p>
<p align="center">
  <img src="assets/pin.gif" width="420" alt="Pinning a screenshot from the card, moving it over a packing list, fading it with a two-finger scroll and resizing it from its edge">
  <img src="assets/copy-text.gif" width="420" alt="Copy Text on the card, then pasting the recognized paragraph into a document">
</p>

Shotcard only reacts to files that look like system captures: the macOS `Screenshot …` or `Screen Recording …` file name, or a fresh file that carries the system's screen-capture marker. Downloaded files (which carry a quarantine flag), hidden files, links and folders, files Shotcard writes itself, old screenshots moved into the folder and everything else leave the clipboard alone.

A kqueue source on the folder wakes Shotcard when a file arrives. There is no polling, and an idle Shotcard uses no CPU.

## Requirements

- macOS 26 or later
- Apple silicon (M1 or later)
- Captures saved as files in Downloads, with the macOS floating thumbnail off
- For names, descriptions and next steps: macOS 27 and the Apple Intelligence model on your Mac

With the thumbnail on, macOS holds each file back for a few seconds and shows a second preview of the same capture. If macOS saves to the Clipboard, Preview, Mail or Messages, no file reaches Downloads. **Set Up**, in the welcome window and in Settings > Capture Setup, fixes all of this with one click, and Settings > Capture Setup shows the state of each part. To do it by hand:

```bash
for key in location location-screenshot location-screenrecording; do
  defaults write com.apple.screencapture "$key" -string "$HOME/Downloads"
done
defaults write com.apple.screencapture target -string file
defaults write com.apple.screencapture show-thumbnail -bool false
```

## Permissions

A welcome window on first launch lists what Shotcard needs, one row each. It never returns on its own. Settings > Permissions shows the same state live, and its Welcome window row has **Show Again**.

| Permission | Why |
|------------|-----|
| **Files & Folders > Downloads** | To see new captures and copy them. macOS asks when you click **Allow…**, and Shotcard starts working the moment you choose Allow. If you chose Don't Allow, click **Allow…** again. If macOS shows no question, System Settings opens at the right list with Shotcard's window beside it. |
| **Login item** | To open at login. The switch in the welcome window starts on. To turn it off later, use Settings > General, or System Settings > General > Login Items. |

macOS answers one such question at a time. If another app's question about a folder is still on screen, Shotcard waits behind it, and Settings > Capture Card says so.

Shotcard asks for nothing else: no screen recording, accessibility, input monitoring or network access.

## Privacy

Zero network calls. The app contains no networking code. Everything stays on your Mac.

| Component | Runs at |
|-----------|---------|
| Capture | macOS itself, unchanged |
| Text and QR recognition | Apple Vision, in process |
| Live Text on pins | Apple VisionKit, in process |
| Names, descriptions and next steps | The Apple Intelligence model on your Mac |
| Clipboard | `NSPasteboard`, local |
| Annotations, redaction | In process; redaction destroys the pixels it covers |

Logs name files only, never pixels or text. Shotcard stores a handful of preferences under `info.gabrimatic.shotcard`, the name and description it gives a screenshot, and, for Add to Calendar, a file that lasts a minute. A two-finger scroll never leaves Shotcard's own windows, so scrolling in other apps is unaffected.

## Limits

- Shotcard watches `~/Downloads` only. If macOS saves captures somewhere else, Settings > Capture Setup says so.
- Names, descriptions and next steps need Show a card and Find text and QR codes on, and a screenshot with no text gets no next step.
- Annotate edits PNG, JPEG, HEIC and TIFF screenshots. PDF captures open in Preview, and get no Copy Text, name or next step.
- Annotations and a crop are drawn into the image when saved and cannot be changed afterwards. Everything can be undone until you save.
- Convert to GIF hands the recording to Gifski, an optional separate app. Shotcard does not include it and does not encode GIFs itself.
- Pins last until you close them or quit Shotcard.
- macOS 27.3 runs an app's Shortcuts actions, Focus filter and Control Center control only when the app is signed by a developer team. Releases have no team signature, so on that system they do not run yet. In a team-signed build the control is a button and does not show the paused state.
- A copy of a screenshot that keeps the capture marker, from `cp` or Finder Duplicate, counts as a new capture unless Shotcard handled the original within the hour.
- After macOS clears its Vision model cache, the first recognition can take up to a minute. Copy Text appears on the card once recognition has finished.

## Build from Source

Requirements: Xcode 27 or later (Swift 6).

```bash
git clone https://github.com/gabrimatic/shotcard.git
cd shotcard
./build.sh --install
```

`scripts/package.sh` builds the release files into `dist/`. Details: [CONTRIBUTING.md](CONTRIBUTING.md).

## Uninstall

Quit Shotcard, delete it from Applications, then clear its settings:

```bash
defaults delete info.gabrimatic.shotcard
```

The login item goes with the app, and Shotcard leaves no other files behind.

macOS keeps saving captures to Downloads without its floating thumbnail. To bring the thumbnail back: `defaults write com.apple.screencapture show-thumbnail -bool true`. To save somewhere else, use Shift-Command-5 > Options > Save to.

## Contributing

Bug reports, ideas and pull requests are welcome: [CONTRIBUTING.md](CONTRIBUTING.md). Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md). Security reports go through [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE).

## Trademarks

Apple, Mac, macOS, Apple Intelligence, Control Center, Finder, Liquid Glass, Live Text, Preview, QuickTime Player, Retina, Shortcuts, Siri, Spotlight, Swift, Vision, VisionKit and Xcode are trademarks of Apple Inc., Gifski, GitHub and Buy Me a Coffee belong to their owners, and this project is independent and not affiliated with or endorsed by any of them.

---

Created by [Soroush Yousefpour](https://gabrimatic.info)

[!["Buy Me A Coffee"](https://www.buymeacoffee.com/assets/img/custom_images/orange_img.png)](https://www.buymeacoffee.com/gabrimatic)
