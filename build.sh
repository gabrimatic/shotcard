#!/bin/zsh
# Builds Shotcard.app into ./build.
#   ./build.sh            build only
#   ./build.sh --install  replace /Applications/Shotcard.app and launch it
set -euo pipefail
cd "${0:A:h}"

TARGET=arm64-apple-macos26.0
FRAMEWORKS=(-framework AppKit -framework SwiftUI -framework ServiceManagement -framework FoundationModels -framework Vision -framework VisionKit -framework AVFoundation
  -framework CoreImage -framework AppIntents -framework UniformTypeIdentifiers)
LIB_SOURCES=(Sources/Shotcard/*.swift Sources/Shared/*.swift)
APP_FLAGS=(-D SHOTCARD_APP)
# The macOS 27 SDK adds one App Intents API that Shotcard uses (see
# Sources/Shared/ToggleShotcardIntent.swift).
SDK_VERSION=$(xcrun --show-sdk-version)
SDK_FLAGS=()
if (( ${SDK_VERSION%%.*} >= 27 )); then SDK_FLAGS=(-D SHOTCARD_SDK_27); fi

APP=build/Shotcard.app
APPEX="$APP/Contents/PlugIns/ShotcardControls.appex"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources" build/meta
SDK=$(xcrun --show-sdk-path)
TOOLCHAIN=$(dirname "$(dirname "$(dirname "$(xcrun -f swiftc)")")")
XCODE_BUILD=$(xcodebuild -version 2>/dev/null | awk '/Build version/ {print $3}')

# App Intents metadata (Shortcuts, Spotlight, Siri, the Focus filter and the control) is read
# from the compiler's constant values, the way Xcode does it.
intents_metadata() { # <module> <binary> <output dir> <sources...>
  local module=$1 binary=$2 out=$3; shift 3
  printf '%s\n' "${@:A}" > "build/meta/$module.sources"
  echo "${PWD}/build/meta/$module.swiftconstvalues" > "build/meta/$module.constvals"
  xcrun appintentsmetadataprocessor --output "$out" --toolchain-dir "$TOOLCHAIN" --module-name "$module" \
    --sdk-root "$SDK" --xcode-version "${XCODE_BUILD:-27A0000}" --platform-family macOS --deployment-target 26.0 \
    --target-triple $TARGET --source-file-list "build/meta/$module.sources" \
    --swift-const-vals-list "build/meta/$module.constvals" --binary-file "$binary" > "build/meta/$module.log" 2>&1 \
    || { cat "build/meta/$module.log" >&2; exit 1; }
}
CONST_FLAGS=(-Xfrontend -const-gather-protocols-file -Xfrontend "${PWD}/scripts/appintents-protocols.json")

swiftc -O -wmo -swift-version 6 -target $TARGET -module-name Shotcard $APP_FLAGS $SDK_FLAGS $FRAMEWORKS $LIB_SOURCES Sources/App/main.swift \
  -o "$APP/Contents/MacOS/Shotcard" -emit-const-values-path build/meta/Shotcard.swiftconstvalues $CONST_FLAGS
intents_metadata Shotcard "$APP/Contents/MacOS/Shotcard" "$APP/Contents/Resources" $LIB_SOURCES Sources/App/main.swift

# The Control Center control: a sandboxed WidgetKit extension inside the app.
swiftc -O -wmo -swift-version 6 -target $TARGET -module-name ShotcardControls -parse-as-library -application-extension $SDK_FLAGS \
  -framework SwiftUI -framework WidgetKit -framework AppIntents -Xlinker -e -Xlinker _NSExtensionMain Extensions/ShotcardControls/Controls.swift Sources/Shared/*.swift \
  -o "$APPEX/Contents/MacOS/ShotcardControls" -emit-const-values-path build/meta/ShotcardControls.swiftconstvalues $CONST_FLAGS
cp Extensions/ShotcardControls/Info.plist "$APPEX/Contents/Info.plist"
intents_metadata ShotcardControls "$APPEX/Contents/MacOS/ShotcardControls" "$APPEX/Contents/Resources" \
  Extensions/ShotcardControls/Controls.swift Sources/Shared/*.swift

cp Resources/Info.plist "$APP/Contents/Info.plist"
# IBM Plex Sans (SIL Open Font License) is registered at runtime by Brand.register().
mkdir -p "$APP/Contents/Resources/Fonts"
cp Resources/Fonts/IBMPlexSans.ttf Resources/Fonts/OFL.txt "$APP/Contents/Resources/Fonts/"
# The icon tool compiles with the app's own mark, so the icon and the menu bar image are one drawing.
# It writes an Icon Composer document, and actool turns that into Assets.car and AppIcon.icns. actool needs
# absolute paths: its helper process keeps the working directory of whichever run started it.
swiftc -parse-as-library -target $TARGET Sources/Shotcard/BrandMark.swift scripts/make-icon.swift -o build/make-icon
build/make-icon build/AppIcon.icon
xcrun actool "$PWD/build/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" --output-format human-readable-text --warnings --errors \
  --output-partial-info-plist "$PWD/build/icon-info.plist" --app-icon AppIcon --include-all-app-icons --enable-on-demand-resources NO \
  --development-region en --target-device mac --minimum-deployment-target 26.0 --platform macosx > build/actool.log \
  || { cat build/actool.log >&2; exit 1; }
[[ -f "$APP/Contents/Resources/Assets.car" ]] || { cat build/actool.log >&2; echo "error: the app icon did not compile" >&2; exit 1; }
rm -rf build/AppIcon.icon build/make-icon build/actool.log build/icon-info.plist build/meta

# Signing. SHOTCARD_SIGN_IDENTITY names a code-signing identity in the keychain, or "-" for ad hoc, which is what
# releases use. A stable identity keeps the Downloads grant across rebuilds (the designated requirement names
# the certificate, not the binary hash). Unset, the build uses the identity named below when the keychain has
# it and signs ad hoc otherwise.
IDENTITY="${SHOTCARD_SIGN_IDENTITY:-Gabrimatic Local Signing}"
if [[ "$IDENTITY" != "-" ]] && ! security find-identity -p codesigning | grep -qF "\"$IDENTITY\""; then
  [[ -n "${SHOTCARD_SIGN_IDENTITY:-}" ]] && { echo "error: signing identity \"$IDENTITY\" not found in the keychain" >&2; exit 1; }
  IDENTITY="-"
  echo "note: no local signing identity, signing ad hoc (macOS asks for permissions again after a rebuild)" >&2
fi
codesign --force --options runtime --timestamp=none --entitlements Extensions/ShotcardControls/ShotcardControls.entitlements \
  -s "$IDENTITY" "$APPEX"
codesign --force --options runtime --timestamp=none -s "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP (signed: ${IDENTITY/#-/ad hoc})"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Shotcard 2>/dev/null || true
  rm -rf /Applications/Shotcard.app
  ditto "$APP" /Applications/Shotcard.app
  rm -rf build
  # Register the control extension and the app's intents with the system now, not at next login.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Shotcard.app
  pluginkit -a /Applications/Shotcard.app/Contents/PlugIns/ShotcardControls.appex 2>/dev/null || true
  open /Applications/Shotcard.app
  echo "Installed and launched /Applications/Shotcard.app"
fi
