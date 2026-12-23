# Contributing

Bug reports, ideas and pull requests are welcome.

## Dev Setup

Requirements: macOS 26 or later on Apple silicon, and Xcode 27 or later (Swift 6).

```bash
git clone https://github.com/gabrimatic/shotcard.git
cd shotcard
./build.sh --install
```

Shotcard has no Xcode project and no package dependencies: `build.sh` compiles with `swiftc`.

Your own builds are signed ad hoc, so macOS can ask for access to Downloads again after a rebuild. To keep your grants, create a self-signed code signing certificate and build with `SHOTCARD_SIGN_IDENTITY="My Local Signing" ./build.sh --install`.

## Project Structure

```
shotcard/
├── .github/                 # Issue and PR templates
├── Sources/Shotcard/        # The app: watcher, matcher, pipeline, card, pin, editor, Settings panes
├── Sources/Kit/             # Windows, permissions, menus, launch and icon code, the same in every app of this family
├── Sources/Shared/          # Code shared with the Control Center extension
├── Extensions/ShotcardControls/  # The Control Center control
├── Resources/               # Info.plist, typeface
├── scripts/                 # package.sh, make-icon.swift, dmg-background.swift
├── docs/                    # SPEC.md, PLATFORM.md, DESIGN.md, the website
├── assets/                  # README images
├── build.sh                 # Build and install
├── install.sh               # One-line installer for releases
├── README.md
├── LICENSE
├── CONTRIBUTING.md
├── CODE_OF_CONDUCT.md
└── SECURITY.md
```

[docs/SPEC.md](docs/SPEC.md) states what must be true; if the README or the code disagree with it, fix them to match, or change the spec in the same pull request.

## Code Style

- Swift 6 with strict concurrency; keep the build free of new warnings.
- Follow [docs/DESIGN.md](docs/DESIGN.md): the ink, ice and accent palette, IBM Plex Sans, SF Symbols as plain line icons, no gradients. Glass only on things you click, and never stacked on glass.
- `Sources/Kit` is shared by several apps. Keep app-specific code out of it.
- Nothing polls. Shotcard reacts to folder events and to what you do on the card.
- Files in Downloads are hostile input. Decode them with system frameworks only, and touch only what looks like a capture.
- Logs name files, never what is in them.
- Fail closed: no card is better than a wrong card.
- No network access, no analytics and no new dependency. A new permission needs a reason in the pull request.
- Respect Reduce Motion, Reduce Transparency and Increase Contrast, and give every control a VoiceOver label.

## PR Checklist

- `./build.sh` succeeds
- The change was tried on a real Mac with a real capture, the card and the action you changed
- Light and dark appearance checked for visual changes, with a screenshot or clip in the pull request
- README and `docs/SPEC.md` updated if behavior changed
- No file content in logs, and no change to what Shotcard stores without saying so in the PR
- No credentials or personal data in any file
- The pull request says what changed and why

## Reporting Issues

Include:

- Shotcard version (Settings > About)
- macOS version and Mac model
- How you installed it (download, `install.sh`, source)
- Steps to reproduce
- What you expected vs. what happened
- Relevant lines from `log show --last 5m --predicate 'subsystem == "info.gabrimatic.shotcard"' --info`

## Releases

1. Set `CFBundleShortVersionString` and raise `CFBundleVersion` in `Resources/Info.plist` and `Extensions/ShotcardControls/Info.plist`.
2. Run `scripts/package.sh` and look at `dist/`. It builds from a clean tree, signs with the release certificate, lays out the disk image, writes `Shotcard-X.Y.Z.zip`, `Shotcard-X.Y.Z.dmg` and `SHA256SUMS.txt`, and checks what it wrote.
3. Tag `vX.Y.Z`, push the tag, and attach the three files to a GitHub release of that tag.

The release certificate lives only in the maintainer's keychain. Do not add a signing identity or credentials to the repository.

## Security

Report vulnerabilities through [GitHub private vulnerability reporting](https://github.com/gabrimatic/shotcard/security/advisories/new), not public issues. Details: [SECURITY.md](SECURITY.md).
