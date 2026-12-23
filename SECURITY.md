# Security Policy

## Privacy by Design

- **All processing is local.** Capture detection, text and QR recognition, the Apple Intelligence reading of each screenshot, annotation and redaction run entirely on your Mac.
- **No network calls.** The app contains no networking code. Apple Vision and VisionKit run in-process, and the Apple Intelligence model runs on this Mac.
- **Nothing is stored beyond what macOS already saved.** Shotcard copies captures to the clipboard and keeps a handful of preferences under `info.gabrimatic.shotcard`. With the reading on, a system-named screenshot gets a real name and a description saved with the file, and Add to Calendar writes a file that lasts a minute. Logs name files only, never pixel or text content.
- **No telemetry, no analytics, no cloud.**
- **Redaction destroys pixels.** A redacted area is an opaque fill; nothing of the original is kept under it. A capture with something redacted or cropped away is saved without the description Shotcard wrote for Spotlight, since that tells what the whole picture showed. Its file name stays, so change it when the name says too much.

## Permissions

| Permission | Why | Scope |
|------------|-----|-------|
| **Files & Folders: Downloads** | To see new captures and copy them | The Downloads folder only |
| **Login item** (optional) | To open at login | `SMAppService`, switchable in Settings |

Shotcard does not ask for Screen Recording, Accessibility, Input Monitoring, Full Disk Access or network access. The Control Center control runs in the App Sandbox with no entitlements beyond the sandbox itself, and its action runs inside the app.

## Stored Data

| Data | Location |
|------|----------|
| Settings | `~/Library/Preferences/info.gabrimatic.shotcard.plist` |
| A calendar file on its way to Calendar | The temporary folder, deleted after a minute |

`defaults delete info.gabrimatic.shotcard` resets everything.

## Trust Boundaries

| Boundary | Trust Level | Notes |
|----------|-------------|-------|
| Shotcard app | Trusted | Built from this repository |
| Files in Downloads | Untrusted | Treated as hostile input: images are decoded by system frameworks, and only files that look like captures are touched |
| Apple Vision, VisionKit | System frameworks | On-device, no data leaves the Mac |
| Gifski | Third-party, optional | Shotcard only hands it a file; it does no encoding itself |
| Release downloads | Signed with the project's own certificate | Self-signed and not notarized. Checksums are in `SHA256SUMS.txt` on each release page, and `install.sh` verifies both |

## Verifying a Download

```bash
shasum -a 256 -c SHA256SUMS.txt --ignore-missing
codesign --verify --strict --verbose=2 /Applications/Shotcard.app
codesign --verify -R='identifier "info.gabrimatic.shotcard" and certificate leaf = H"af886396ab83ddd65e76624977d031066311e58b"' /Applications/Shotcard.app
```

The last line passes only for a build signed with this project's release certificate, which every release from 1.1.0 on carries. `install.sh` runs the same checks before it installs anything.

## Supported Versions

Only the latest release receives fixes.

## Vulnerability Reporting

Report vulnerabilities responsibly:

1. **Do not open a public issue.**
2. Use [GitHub's private vulnerability reporting](https://github.com/gabrimatic/shotcard/security/advisories/new) to submit.
3. Include:
   - Steps to reproduce
   - Demonstrated impact
   - Affected version and macOS version
   - Suggested fix (if any)

Expect acknowledgment within 48 hours.
