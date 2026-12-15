# Shotcard specification

This file is the single source of truth. README and PLATFORM.md describe what ships; where they disagree with this file, this file wins and the other changes to match.

## 1. Product

A menu bar app (agent app, `LSUIElement`, no Dock icon in any state) for macOS 26 and later, bundle id `info.gabrimatic.shotcard`. macOS keeps capturing: Shift-Command-3, 4, 5, window capture and recording work unchanged. Shotcard watches `~/Downloads`, where macOS saves captures (`location` set, `show-thumbnail` false), copies each new capture to the clipboard at once and shows a Liquid Glass card for it.

## 2. Functional requirements

### 2.1 Detection (only real captures)
- F1. A new file counts as a capture only if it is fresh (created in the last 60 s; for a recording, created or modified) and either its name matches the macOS `Screenshot …`, `Screen Shot …` or `Screen Recording …` pattern or it carries the screen-capture marker (`kMDItemIsScreenCapture`), whatever its name. Only a plain file counts: a link, a folder or anything else under a capture's name is left alone. So is an image of more than 100 million pixels, which no display produces.
- F2. Never touched, and the clipboard never changes for: downloaded files (quarantine flag), hidden files, files Shotcard writes itself (drop, Save As, annotate save, a name it gives a screenshot), old screenshots moved or copied into Downloads, renamed or duplicated captures, and any other file in Downloads. A duplicate is a file with the content of a capture handled in the last hour (Finder Duplicate and `cp` keep the marker and give the copy a new creation date, so the content decides) that does not carry the system's name; the system's own name always counts as a new capture, since a second screenshot of an unchanged screen has the same pixels. The system's own name is the English one or, on a file that carries the marker, the same shape in another language (`Bildschirmfoto 2026-10-29 um 19.19.42.png`).
- F3. The file is processed only after it stops growing (recordings), and a recording is copied and shown only once it can be opened: a movie gets its header when the recording ends, so a file that merely paused is waited for, up to 30 s while it changes and 4 s once it does not. File to clipboard in under 1 s for a finished screenshot.
- F4. Watching is a kqueue source on the folder. No polling. If Downloads access is missing the menu says "Waiting for access to Downloads…" and the app recovers within seconds of the grant, with no restart.
- F5. Pause (manual, or by Focus filter) stops copying and cards, and dismisses cards on the pause transition.

### 2.2 Clipboard
- F6. Screenshots go on the pasteboard as PNG data plus the file URL. Recordings go on as the file URL. A capture saved in another format is converted at its own resolution, and a PDF capture also offers its first page as a picture. A copy of an edited or pinned picture keeps the capture's size in points.
- F7. Moving a capture to the Trash leaves no dead file link on the clipboard.

### 2.3 Capture card
- F8. A Liquid Glass card (280 x 188 pt) springs in from the bottom corner (bottom right or bottom left, Settings), on the display under the pointer, inside the visible frame (clear of Dock, menu bar, Stage Manager), on every Space and over full-screen apps, without taking focus.
- F9. It stays while the pointer is on it, and leaves after 4, 6 (default), 10 or 20 s, or never (Until dismissed). With VoiceOver on it stays until dismissed.
- F10. Hover shows buttons: Close, Pin to screen (images only), the next step when there is one, Copy (Copy File for recordings), Save As…, and a tool row: Show in Finder, Annotate (images), Copy Text (when OCR found text), Open Link from QR Code (when a web QR code is found), Copy Description (when the model described the screenshot), Trim in QuickTime Player (recordings), Convert to GIF with Gifski (recordings, only if Gifski is installed), Move to Trash. The icon under the pointer lights up and the card shows a tool's name at once. A confirmation (Copied, Saved) takes the place of Copy and Save As for its moment while the other controls stay, and a click on the picture opens nothing until it is gone. Copy Description holds its place, dimmed, while the model looks, so no tool moves under the pointer.
- F11. Click a screenshot opens the annotate editor; click a recording plays it.
- F12. Drag-out carries a file promise, the file URL and, for a PNG, PNG data. A drop removes the card, and a drag that ends past the screen edge dismisses it.
- F13. Two-finger swipe toward the screen edge dismisses (follows fingers 1:1, dismiss past 35% of the width or on a fast flick, rubber band the wrong way, vertical scroll passes through, mouse wheel never dismisses, haptic tick at the threshold). A swipe that sends nothing for 3 s is finished as if the fingers had lifted.
- F14. Several captures in quick succession form a stack of up to four, newest in front, a count badge, fanned out on hover. A fifth capture pushes out the oldest card. The controls follow the card under the pointer after arrivals or departures. A capture arriving mid-swipe settles the swipe.
- F15. Recordings show a poster frame (transform applied) and the duration. Only a recording that cannot be opened at all shows the file icon.

### 2.4 Actions
- F16. Copy, Save As… (target check), Show in Finder, Move to Trash, Close as named. The Save As… panel opens on the display the card is on.
- F17. Copy Text: on-device Vision text recognition (accurate, auto language, correction) runs once per screenshot that gets a card, in the background at utility priority. The button shows only when text exists. QR codes with web links offer Open Link. A PDF capture is not read.
- F18. Look (macOS 27 with the vision-capable on-device model, on by default, Settings > Capture Card): after Vision, the model gets the picture and its text and returns a name, a one-sentence description and a kind. Look follows Vision, so it runs only for a screenshot that gets a card with Find text and QR codes on. The model takes one screenshot at a time, and a waiting one holds no picture; after a burst, a screenshot whose card has already left is skipped while others wait. One next step shows on the card, at rest and on hover, when the screenshot has text: Copy Code (the code pass, checked against Vision's words), Copy Table (rows rebuilt from text positions, no model), Copy Total (titled with the amount, which must appear in Vision's text), Add to Calendar (date from the system detector, an .ics file Calendar confirms), See Fix (cause and fix, opens on the card). A screenshot read as code or as nothing in particular counts as an error when its text holds error words. VoiceOver reads the description.
- F19. Naming (on by default, needs Look): a system-named screenshot becomes `<name> <its date and time>.<ext>`; a name the user chose, a recording and a file being dragged or saved are left alone. The clipboard follows the name unless something else was copied. The description goes in `kMDItemFinderComment` for Spotlight, and Copy Description copies it. A card that left the stack keeps its file name, from the moment it is told to leave.
- F20. Pin: a floating always-on-top glass window, draggable, resizable from edges and by pinch, scroll with two fingers changes opacity down to 20%, the percentage readout stays opaque. Live Text on the pin (select text, click links and dates, look up, translate), off when Find text and QR codes is off. The first drag over text selects it, also on a pin that was not in front. Esc or Command-W closes; Command-C copies selection or the picture. Right-click has Copy, Copy All Text, Show in Finder, Opacity 100%, 75%, 50% and 25%, and Close. New pins cascade a step down and right. Pins last until closed or quit. A pin whose file was moved still copies its picture. A closed pin frees its window and its picture.
- F21. Annotate: built-in editor with arrow, box, highlight, text, redact (opaque fill, no pixels kept), in accent, ice or ink, picked from three swatches in the toolbar. It opens on the display the card was on, and the pointer over the picture is a crosshair, or an I-beam for text. Shift gives straight arrows and square boxes. Keys A R H T B on the canvas only, undo, redo, Command-C copies the edited image. Save (Command-S) writes over the original at Retina resolution, keeps the capture marker, copies the result. Esc or the close button leaves, and asks first when there are marks. Open in Preview for system Markup. PNG, JPEG, HEIC, TIFF; PDF opens in Preview.
- F22. Convert to GIF opens the recording in Gifski, an optional separate app that Shotcard does not include. Shotcard does not encode GIFs.

### 2.5 Menu bar
- F23. Status icon (dims when paused), shown by default and switched off with Settings > General > Show menu bar icon. With the setting off Shotcard creates no status item at all, takes no room next to the notch and shows no note about it; every function stays in Settings, and opening Shotcard again from Finder or Spotlight shows Settings. Independently of that setting, since macOS 26 the system decides which apps may show a menu bar icon (System Settings > Menu Bar > Allow in the Menu Bar); an app that is not allowed has no icon and cannot change that. Shotcard notices (its icon window has no height or no display), shows a quiet, dismissible info note (not a warning) with a Menu Bar Settings link at the top of Settings > General (hiding it is remembered), opens Settings once by itself, and opens it whenever Shotcard is opened again from Finder or Spotlight. Menu: first line Shotcard with its state (Copying new captures, Paused, Paused by Focus), a Waiting, Grant Access or Finish Setup item when needed (each opens Settings > Permissions), Pause Shotcard, Open Downloads (Command-O), Settings… (Command-comma), About Shotcard, Quit Shotcard (Command-Q). Symbols on items.

### 2.6 Settings (one window, flat sidebar)
- F24. Panes: General (Pause Shotcard, Launch at login, Haptic feedback, Show menu bar icon), Capture Card (Show a card, Keep it on screen, Position, Find text and QR codes, Look at screenshots with Apple Intelligence, Name screenshots by what they show), Permissions (state of each macOS capture setting, Set Up, detects Clipboard, Preview, Mail, Messages destinations; a Permissions section with the live state of Downloads access and the login item, each with the button that moves it forward; a Welcome window row with Show Again), Shortcuts & Focus (the six App Shortcuts as plain rows, Open Shortcuts, Open Focus Settings, Open Control Center Settings), About (icon, version, one line, copyright, and a Using Shotcard section). The window title follows the pane, the window is resizable and zoomable (minimum 680 x 500 pt, 720 x 540 pt by default) and remembers its size. Every pane keeps the sidebar rows visible. The Up and Down arrows move through the panes. Command-W closes, Command-comma opens.
- F25. Defaults keys in `info.gabrimatic.shotcard`: paused, focusPaused, showCard, cardDuration, cardCorner, haptics, recognizeText, readShots, nameShots, showMenuBarIcon (default on), menuBarNoteDismissed, menuBarHintShown, loginConfigured, onboardingDone.

### 2.7 System integration
- F26. App Intents: Copy Latest Capture, Copy Text from Image, Pin Latest Screenshot, Pause Shotcard, Resume Shotcard, Toggle Shotcard, each with Siri phrases and a Spotlight entry, and Pause or Resume Shotcard, which takes a Paused value in Shortcuts. Focus filter pausing during a chosen Focus. Control Center control (button) pausing or resuming.
- F27. Login item through `SMAppService`. Launch at login starts on: the first launch registers it, the welcome window and Settings show the real state, and the switch is the user's after that. To turn it off: the switch in Settings > General, or System Settings > General > Login Items.
- F28. A main menu behind the keys: Command-A, C, V, X, Z, Command-W, Command-M, Command-H, Command-comma, Command-? and Command-Q work while a Shotcard window is in front. macOS shows no menu bar for an app without a Dock icon, so the menu itself is never on screen.

### 2.8 First run, About and Help
- F29. First launch shows a welcome window (a line about the app, one row per thing it needs, the Launch at login switch, Done). The folder watcher does not start until the Downloads row's Allow… is pressed or the window ends, so macOS asks from the button. Each row's status follows the watcher with no relaunch: waiting while macOS asks, "Open System Settings" (Files & Folders) only after a refusal, "Allowed" with a check on the row's title line once the folder is readable. The capture settings row says "Ready" once macOS saves captures the way Shotcard needs. Done, Esc and the close button all end it the same way and set `onboardingDone`; it never returns on its own, only through Settings > Permissions > Welcome window > Show Again. Opening Shotcard again before it is finished shows it. The window is exactly as tall as its content.
- F30. About Shotcard opens a window (icon, version and build, one line, copyright). Command-? opens Settings > About, which has a "Using Shotcard" section. Esc and Command-W close the About and welcome windows.
- F31. A second launch hands over to the running copy and exits. The running copy, like an open from Finder or Spotlight, shows the welcome window until it is finished and Settings after that. SIGTERM is a normal quit.

## 3. Quality requirements

- Q1. Apple's latest design language for controls and glass: Liquid Glass, concentric radii, springs (`.snappy`, `.smooth`, `.bouncy`) that run at the display rate (120 Hz), no animation timers. Correct in light and dark.
- Q2. Reduce Motion gives fades instead of springs and fly-outs. Reduce Transparency gives solid surfaces and a card shadow that follows the rounded corners. Increase Contrast gives a visible border. Low Power Mode and high thermal state give fades. VoiceOver labels on every control. Every card control is in the accessibility tree at all times, hovered or not, so Voice Control and Switch Control reach it.
- Q3. Idle: near 0% CPU, no wake-ups, lean memory (0.0% CPU, 0 idle wake-ups, 32 MB footprint).
- Q4. No crashes. Swift 6 strict concurrency.
- Q5. Secure by default: input files are untrusted; logs hold file names only, never pixel or text content; redaction destroys pixels; no network access; no sensitive storage; two-finger scroll never leaves Shotcard's own windows.
- Q6. Release builds are signed ad hoc. A local build signs with the identity named in `SHOTCARD_SIGN_IDENTITY` (`-` forces ad hoc) or, when present, a stable local one, so the Downloads grant survives rebuilds; with ad hoc signing macOS may ask for Downloads access again after an update. No launchd agents beyond the app's own login item.

## 4. Known limits

Watches `~/Downloads` only. A screenshot Shotcard never handled, copied into Downloads by a tool that keeps the capture marker (`cp`), counts as a new capture: the marker and a fresh creation date are all that is left to tell it from a capture saved under a custom name. Without the system's permission for the menu bar icon (see F23) Shotcard runs without an icon. First Copy Text after a Vision cache clear can take up to a minute. Annotations are flattened on save. macOS 27.3 runs an app's App Intents only when the app is signed by a developer team, so in an ad hoc or locally signed build the Shortcuts, Siri and Spotlight actions, the Focus filter and the Control Center control do not run (the system log says `Rejecting invalid client due to requiresValidatedBundle`). The Control Center control is a button, not a toggle, until a team-signed build exists. Pins end on quit.

## 5. Running without the menu bar icon

Some people turn the icon off, either with Settings > General > Show menu bar icon or in System Settings > Menu Bar > Allow in the Menu Bar, for example to leave room next to the notch. That is a supported setup. The app must work fully without its icon: opening the app again from Finder or Spotlight shows its Settings window, and every function stays reachable there. Shotcard never asks the user to turn the icon back on.

## 6. App conventions

Shotcard is meant to behave like a first-class Mac app. Every item below is required.

1. **First-run onboarding:** a welcome window on first launch. It says in one line what the app does, then lists each permission the app needs, one row per permission, each with:
   - a button ("Allow…") that triggers the real macOS system prompt, so macOS itself adds the app to the list and asks. The user never has to press "+" in System Settings.
   - a live status ("Allowed") that shows a check the moment access is granted, with no relaunch.
   - a fallback "Open System Settings" button to the exact pane, only if the prompt was already denied.

   Then a "Launch at login" switch showing the real state and a Done button. Done, Esc and the close button end it the same way, and it never returns on its own.
2. **Ask at first need too:** if a feature needs a permission that is not granted, the app asks at that moment, then shows a clear "not allowed yet" state with one button. It never fails silently.
3. **Info.plist completeness:** a usage-description string for every permission used, in plain, friendly language, plus a display name, a version and build, a copyright line, an application category, `LSUIElement` and the app icon.
4. **Reopen behavior:** opening the app again from Finder or Spotlight while it runs shows its welcome window until that is finished, and its Settings window after that. The menu bar icon may be hidden by the user, and everything stays reachable without it.
5. **Standard keys while a window is in front:** the app keeps a main menu behind them, with an App menu (About Shotcard, a window with icon, version, one-line description and copyright; Settings…, Command-comma; Quit, Command-Q), an Edit menu so copy, paste and undo work in every text field, a Window menu, and Help (Command-?) opening Settings > About, with its short usage section. Command-W closes windows, and Esc closes sheets and popovers. No Dock icon, ever, which also means macOS shows no menu bar for the app.
6. **Settings window:** a sidebar Settings window with a remembered size, and a Permissions pane showing each permission's live status with the button that moves it forward. Its "Welcome window" row has "Show Again", which replays onboarding.
7. **Single instance:** a second launch hands over to the first one.
8. **Polish everywhere:** light and dark mode, accent color, Reduce Motion, Reduce Transparency and Increase Contrast respected, VoiceOver labels, keyboard navigation in every window, and no layout jumps. Copy is short, human and consistent.

## 7. Design language

docs/DESIGN.md is binding for every surface, icon and word in this app.
