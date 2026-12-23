#!/bin/zsh
# Builds the app from a clean tree and writes the release files into ./dist:
#   Shotcard-<version>.zip   the app, for install.sh and direct download
#   Shotcard-<version>.dmg   a disk image to drag the app to Applications from
#   SHA256SUMS.txt        checksums of both
# Then it checks what it wrote. The version comes from Resources/Info.plist.
#
# A release is signed with the project's own certificate, not ad hoc. It is self-signed, so macOS still asks
# to confirm the first open, but it stays the same from release to release: macOS sees an update as the same
# app and keeps its permissions. install.sh checks for this certificate.
set -euo pipefail
cd "${0:A:h}/.."

NAME=Shotcard
EXTENSIONS=(ShotcardControls)
EXTENSION_PLISTS=(Extensions/ShotcardControls/Info.plist)
RELEASE_IDENTITY="Gabrimatic Local Signing"
RELEASE_CERTIFICATE=af886396ab83ddd65e76624977d031066311e58b

fail() { echo "error: $1" >&2; exit 1; }
version_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1"; }

[[ "$(uname -m)" == "arm64" ]] || fail "$NAME builds on Apple silicon only."
security find-identity -p codesigning | grep -qi "$RELEASE_CERTIFICATE" \
  || fail "the release certificate is not in this keychain. Use ./build.sh for a build of your own."
VERSION=$(version_of Resources/Info.plist)
[[ "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || fail "version \"$VERSION\" in Resources/Info.plist is not x.y.z."
for plist in $EXTENSION_PLISTS; do
  [[ "$(version_of $plist)" == "$VERSION" ]] || fail "$plist is at $(version_of $plist), the app at $VERSION."
done

ZIP="$NAME-$VERSION.zip"
DMG="$NAME-$VERSION.dmg"
APP="build/$NAME.app"
WORK=$(mktemp -d)
MOUNT=""
cleanup() {
  [[ -n "$MOUNT" ]] && hdiutil detach "$MOUNT" -quiet -force 2>/dev/null || true
  rm -rf "${WORK:?}"
}
trap cleanup EXIT

env "${NAME:u}_SIGN_IDENTITY=$RELEASE_IDENTITY" ./build.sh
[[ -d "$APP" ]] || fail "$APP was not built."

rm -rf dist
mkdir dist

# The zip: ditto keeps the bundle's signature, symlinks and extended attributes intact.
ditto -c -k --keepParent "$APP" "dist/$ZIP"

# The disk image. Finder lays out its window: the app on the left, Applications on the right, the picture behind.
swiftc -parse-as-library -swift-version 5 scripts/dmg-background.swift -o "$WORK/background"
hdiutil create -quiet -size 60m -volname "$NAME" -fs HFS+ -ov "$WORK/layout.dmg"
MOUNT="/Volumes/$NAME"
[[ ! -e "$MOUNT" ]] || fail "$MOUNT is in use. Eject it first."
hdiutil attach "$WORK/layout.dmg" -quiet -noautoopen
ditto "$APP" "$MOUNT/$NAME.app"
ln -s /Applications "$MOUNT/Applications"
mkdir "$MOUNT/.background"
"$WORK/background" "$NAME" Resources/Fonts/IBMPlexSans.ttf "$MOUNT/.background/window.tiff"
cp "$APP/Contents/Resources/AppIcon.icns" "$MOUNT/.VolumeIcon.icns"
xcrun SetFile -a C "$MOUNT"
osascript - "$NAME" <<'APPLESCRIPT'
on run {volumeName}
  tell application "Finder"
    tell disk volumeName
      open
      tell container window
        set current view to icon view
        set toolbar visible to false
        set statusbar visible to false
        set pathbar visible to false
        set bounds to {200, 160, 800, 588}
      end tell
      set options to icon view options of container window
      set arrangement of options to not arranged
      set icon size of options to 112
      set text size of options to 13
      set background picture of options to file ".background:window.tiff"
      set extension hidden of item (volumeName & ".app") to true
      set position of item (volumeName & ".app") to {170, 190}
      set position of item "Applications" to {430, 190}
      close
      -- Finder writes a window's size only when it changes in a window that was reopened.
      open
      delay 1
      set bounds of container window to {200, 160, 790, 578}
      delay 1
      set bounds of container window to {200, 160, 800, 588}
      delay 2
      close
    end tell
  end tell
end run
APPLESCRIPT
sync
for attempt in 1 2 3 4 5; do hdiutil detach "$MOUNT" -quiet && break; [[ $attempt -lt 5 ]] || fail "$MOUNT could not be ejected."; sleep 2; done
MOUNT=""
hdiutil convert "$WORK/layout.dmg" -quiet -format ULFO -o "dist/$DMG"

(cd dist && shasum -a 256 "$ZIP" "$DMG" > SHA256SUMS.txt)

# Verify what was written, not what was meant to be written.
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Resources/Info.plist)
verify_app() { # <app> <label>
  local app=$1 label=$2
  codesign --verify --strict --deep "$app" || fail "$label: the signature does not verify."
  codesign --verify -R="identifier \"$BUNDLE_ID\" and certificate leaf = H\"$RELEASE_CERTIFICATE\"" "$app" \
    || fail "$label: not signed with the release certificate."
  [[ "$(lipo -archs "$app/Contents/MacOS/$NAME")" == "arm64" ]] || fail "$label: $NAME is not arm64 only."
  [[ "$(version_of "$app/Contents/Info.plist")" == "$VERSION" ]] || fail "$label: wrong version."
  [[ -f "$app/Contents/Resources/AppIcon.icns" ]] || fail "$label: the icon is missing."
  [[ -d "$app/Contents/Resources/Metadata.appintents" ]] || fail "$label: the App Intents metadata is missing."
  for extension in $EXTENSIONS; do
    local bundle="$app/Contents/PlugIns/$extension.appex"
    [[ -d "$bundle" ]] || fail "$label: $extension.appex is missing."
    codesign -d --entitlements - "$bundle" 2>/dev/null | grep -q 'com.apple.security.app-sandbox' \
      || fail "$label: $extension.appex has no sandbox entitlement."
    [[ "$(version_of "$bundle/Contents/Info.plist")" == "$VERSION" ]] || fail "$label: $extension.appex has the wrong version."
  done
  echo "  ok: $label"
}

echo "Verifying:"
mkdir "$WORK/unzip"
ditto -x -k "dist/$ZIP" "$WORK/unzip"
verify_app "$WORK/unzip/$NAME.app" "zip"

hdiutil verify -quiet "dist/$DMG" || fail "the disk image does not verify."
MOUNT="$WORK/mount"
mkdir "$MOUNT"
hdiutil attach "dist/$DMG" -quiet -readonly -nobrowse -noautoopen -mountpoint "$MOUNT"
[[ -L "$MOUNT/Applications" ]] || fail "the disk image has no Applications shortcut."
[[ -f "$MOUNT/.DS_Store" && -f "$MOUNT/.background/window.tiff" ]] || fail "the disk image has no window layout."
verify_app "$MOUNT/$NAME.app" "dmg"
hdiutil detach "$MOUNT" -quiet
MOUNT=""

(cd dist && shasum -a 256 -c SHA256SUMS.txt >/dev/null) || fail "the checksums do not match."
echo "  ok: checksums"

rm -rf build
echo
echo "Packaged $NAME $VERSION in dist/:"
ls -lh dist | tail -n +2
