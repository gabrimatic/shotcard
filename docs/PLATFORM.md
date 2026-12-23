# Platform audit

This audit lists what macOS 26 and 27 and Mac hardware offer, and what Shotcard does with each. **Adopted** means the capability ships. **Not adopted** gives the reason, so the decision is on record.

Shotcard runs on macOS 26 and later on Apple silicon and builds with Xcode 27 or later. A capability that needs macOS 27 says so.

## Adopted

| Capability | How Shotcard uses it |
| --- | --- |
| **SwiftUI Liquid Glass** | The capture card is `glassEffect(.regular)` in a continuous rounded rectangle, with its thumbnail inset concentrically (`ConcentricRectangle` inside `containerShape`). Hover controls sit on the screenshot itself, so they are clear glass over a dark base, per Apple's guidance for glass over rich media. A `GlassEffectContainer` holds the card's controls so they render in one pass. The pin window frames the image in glass. Settings uses standard controls beside a flat sidebar of panes. |
| **CoreText font registration** | IBM Plex Sans (one variable file, SIL Open Font License) ships in `Contents/Resources/Fonts`. `Look` registers it for the process with `CTFontManagerRegisterFontsForURL` the first time type is drawn, and names its instances by PostScript name (`IBMPlexSans-Light` to `-SemiBold`). Every surface the app draws itself uses it; native controls keep the system font. |
| **Vision** | `RecognizeTextRequest` (accurate, automatic language detection, language correction) runs once per screenshot that gets a card, in the background at utility priority. The result drives Copy Text, which shows only when text exists. `DetectBarcodesRequest` finds QR codes, and Open Link appears when one holds a web link. |
| **VisionKit Live Text** | A pinned screenshot is read by `ImageAnalyzer` (text and machine-readable codes). An `ImageAnalysisOverlayView` sits over the picture: drag over text to select it, click links, dates and phone numbers, right-click text for Look Up, Translate and Share. The layer takes the pointer only where VisionKit has something under it, so a drag anywhere else still moves the pin. Command-C copies the selection, or the picture when nothing is selected. Off when "Find text and QR codes" is off. |
| **Foundation Models** | On macOS 27 the on-device model looks at each screenshot, picture and text, and returns a name, a one-sentence description and the kind of thing it shows. A focused pass for that kind then fills the card's next step. Copied values are checked against what Vision read. The named file keeps its date and stays a capture. It runs after Vision, so it needs "Find text and QR codes" on. Off on macOS 26, and when the model is not available. |
| **AVFoundation** | Recordings show a poster frame (`AVAssetImageGenerator`, preferred track transform applied) and their duration. |
| **Force Touch haptics** | `NSHapticFeedbackManager`: an alignment tick when a swipe passes the dismiss threshold, one when it drops back, a level change when pin opacity hits its floor or 100%, and a generic tap when a pin opens. There are no haptics on plain clicks, because the trackpad click is already physical. A Settings switch turns them off. |
| **Trackpad gesture phases** | A two-finger horizontal swipe on a card follows the fingers 1:1 and dismisses it past 35% of the card width or on a fast flick, with a rubber band when you pull the wrong way. Momentum left over from an earlier scroll is ignored, vertical scrolls pass through, and a mouse wheel never dismisses. On a pin, scrolling changes its opacity and pinching resizes it. |
| **Drag and drop with file promises** | Dragging a card gives an `NSFilePromiseProvider` that also offers the file URL and, for a PNG, PNG data. Finder, Mail, chat apps and editors each take the form they understand. A drop into the watched folder is not detected as a new capture. |
| **ProMotion 120 Hz** | All motion is SwiftUI springs (`.snappy`, `.smooth`, `.bouncy`), which run at the display's native rate. There are no timers in the animation path. |
| **App Intents: Shortcuts, Spotlight, Siri** | Copy Latest Capture, Copy Text from Image (on any image file, or the latest screenshot), Pin Latest Screenshot, Pause Shotcard, Resume Shotcard, and Toggle Shotcard. App Shortcuts give Siri phrases ("Pause Shotcard" and "Resume Shotcard" are separate intents, so each does what it says in any state; only "Toggle Shotcard" flips it) and Spotlight entries. Pause or Resume Shotcard takes a Paused value in Shortcuts. The build generates the metadata. **Limit:** macOS 27.3 runs an app's intents, its Focus filter and its control only when the app is signed by a developer team, so they do not run in these releases or in a local build. |
| **Focus filters (SetFocusFilterIntent)** | The Shotcard filter pauses Shotcard during a chosen Focus, for example while presenting, and resumes it when the Focus ends. It never changes your own Pause switch. |
| **WidgetKit controls (ControlWidget)** | A Control Center and menu bar control pauses or resumes Shotcard. Its intent runs only inside the app (`allowedExecutionTargets = .main`). **Limit:** it is a button, so it cannot show whether Shotcard is paused. The HIG control is a `ControlWidgetToggle` with an `isOn` value, and the sandboxed extension can read the app's state only through an app group, which needs a provisioning profile from a developer team. Releases carry the project's own certificate, which has no team, so the toggle waits for a team-signed build. |
| **Accessibility** | VoiceOver labels on every control, every card control is in the accessibility tree whether or not the pointer is on the card, and card actions stay visible while VoiceOver is on. Reduce Motion swaps springs and the swipe fly-out for fades. Reduce Transparency gives solid surfaces and Increase Contrast a visible border. Settings works fully from the keyboard. |
| **Low Power Mode and thermal state** | In Low Power Mode, or when the Mac runs hot, cards fade instead of springing. |
| **Multiple displays, Spaces, full screen, Stage Manager** | The card appears on the display under the pointer, inside its visible frame, so it stays clear of the Dock, the menu bar and Stage Manager's strip. It joins every Space and full-screen apps without taking focus. Cards and pins move to a remaining display when theirs is removed, and join all applications (`canJoinAllApplications`), so Stage Manager leaves them in place while one of Shotcard's windows makes it a regular app. |
| **ServiceManagement** | The login item (`SMAppService`), registered when the welcome window closes. |
| **Regular app while a window is open** | An accessory app's window cannot be found again once it is covered, and macOS may refuse to bring it forward. So Shotcard is a regular app, with a Dock icon and a menu bar, for as long as Settings, the editor or another window of it is open. Cards and pins are floating panels and never change that. |
| **`TCCAccessPreflight`** (private) | Tells whether Downloads was never asked for, refused or allowed, live and without a prompt: macOS has no public call for a folder. Loaded at run time. Without it, trying to list the folder is the answer. |
| **os.Logger** | Logs file names only, never pixel or text content. |
| **Code signing** | Releases are signed with the project's own self-signed certificate, the same one every time, so an update keeps access to Downloads. They are not notarized. A local build can sign with an identity of its own (`SHOTCARD_SIGN_IDENTITY`). |

## Not adopted, and why

| Capability | Reason |
| --- | --- |
| **ScreenCaptureKit in the app** | Shotcard improves what happens after macOS takes the capture. The system's own Shift-Command-3, 4 and 5 and recording keep working unchanged. Capturing itself would need the Screen Recording permission and would duplicate the system's tools. |
| **Quick Look Markup** | QuickLookUI on macOS has no public editing API. `QLPreviewPanel` and `QLPreviewView` preview only. Shotcard has its own editor (arrow, box, highlight, text, redact and crop, with marks that stay editable), and offers Open in Preview for the system Markup tools. |
| **PaperKit** | `PaperMarkupViewController` is the system's markup canvas and toolbar on macOS 26. Its feature set (shapes, lines, text, drawing, images, loupes) has no redaction, and redaction that cannot be undone is the one tool a screenshot editor must have. Mixing a PaperKit canvas with a separate redaction pass would give two undo stacks and two looks in one window. Shotcard's editor draws the same Apple-style marks and redacts with an opaque fill. |
| **PencilKit** | Freehand ink is for drawing with a pen. Screenshots get arrows, boxes, highlights and text. |
| **Image Playground** | Generating images has no place in a tool that handles the user's own captures. |
| **Translation** | Copied text can be translated anywhere with the system Translate service. A translate button on the card would add clutter for a rare need. |
| **Writing Tools** | Shotcard has no editable text views. The editor's text labels are a few words long. |
| **Metal shaders** | The card is a still image under glass. Springs and glass do the motion, and a custom shader effect would be decoration with a GPU cost on every capture. |
| **Force click (pressure stages)** | On a Mac, force click means Look Up or Quick Look. A plain click on a card already opens the editor or the recording, so force click would duplicate it. |
| **User notifications** | The card is the notification. A second banner for the same capture would show the same thing twice. |
| **WidgetKit desktop widget** | A widget extension is sandboxed and cannot read Downloads. A "latest capture" widget would need captures copied into a shared container, so a second copy of every screenshot. |
| **Spatial audio, head tracking, AVAudioEnvironmentNode** | macOS already plays the shutter sound. Shotcard adds no sound. |
| **Touch ID (LocalAuthentication)** | Shotcard stores nothing sensitive. Screenshots stay where macOS saved them. |
| **Core Spotlight indexing** | Spotlight already indexes the files in Downloads, including text it recognizes. |
| **Ambient light, display brightness** | Glass adapts to its background on its own. |
| **CADisplayLink** | SwiftUI drives every animation at the display rate. A manual display link would only add work. |
| **Camera, microphone, Bluetooth, Handoff, iCloud** | Not used by a capture tool that works on one Mac. |

## Performance

- Idle, with the folder watch running, measured over 40 s: under 0.01% CPU and one wake-up in 20 s. Memory: 10 MB physical footprint after launch, about 40 MB once a card or a window has been up. The watch is a kqueue source on the folder and does nothing while the folder is quiet.
- From file to clipboard: under 1 s, including the wait for the file to stop growing.
- Vision on a screenshot: about 0.1 s with the system's model cache warm. After the cache is cleared, the first request can take up to a minute.
