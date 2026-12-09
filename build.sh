#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds Nifto.app with Swift Package Manager only (no Xcode project).
#
#   ./build.sh            release build  -> build/Nifto.app
#   ./build.sh --debug    debug build
#   ./build.sh --run      build, then (re)launch the app
#
# Signing: uses the first "Apple Development" certificate found in the keychain,
# so macOS keeps granted permissions between builds. Falls back to ad-hoc signing
# (permissions then reset at each build). Override with NIFTO_SIGN_IDENTITY.

set -euo pipefail

# --- Single source of truth for the app identity -----------------------------
APP_NAME="Nifto"
BUNDLE_ID="io.github.paulo1506.nifto"
VERSION="0.1.0"
MIN_MACOS="26.0"
# -----------------------------------------------------------------------------

cd "$(dirname "$0")"

CONFIG="release"
RUN_AFTER=false
for arg in "$@"; do
    case "$arg" in
        --debug) CONFIG="debug" ;;
        --run) RUN_AFTER=true ;;
        -h|--help) sed -n '4,12p' "$0"; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 1 ;;
    esac
done

BUILD_NUMBER=$(git rev-list --count HEAD 2>/dev/null || echo 1)
APP="build/${APP_NAME}.app"

echo "==> Compiling ($CONFIG)"
swift build -c "$CONFIG" --product "$APP_NAME"
BIN_DIR=$(swift build -c "$CONFIG" --show-bin-path)

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"

# SwiftPM records the deployment target ($MIN_MACOS) as the SDK version. macOS reads that
# number to pick the look: an app "built with an older SDK" gets that version's design
# instead of the current one. Record the real SDK.
SDK_VERSION=$(xcrun --sdk macosx --show-sdk-version)
vtool -set-build-version macos "$MIN_MACOS" "$SDK_VERSION" -replace \
    -output "$APP/Contents/MacOS/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
cp Resources/Icons/AppIcon.icns Resources/Icons/MenuBarIcon.pdf "$APP/Contents/Resources/"

sed -e "s|__BUNDLE_ID__|${BUNDLE_ID}|g" \
    -e "s|__APP_NAME__|${APP_NAME}|g" \
    -e "s|__VERSION__|${VERSION}|g" \
    -e "s|__BUILD_NUMBER__|${BUILD_NUMBER}|g" \
    -e "s|__MIN_MACOS__|${MIN_MACOS}|g" \
    Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"

IDENTITY="${NIFTO_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
    IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null \
        | awk '/Apple Development/ { print $2; exit }')
fi
if [[ -z "$IDENTITY" ]]; then
    IDENTITY="-"
    echo "==> Signing ad-hoc (no Apple Development certificate found)"
else
    echo "==> Signing with $IDENTITY"
fi
codesign --force --options runtime --timestamp=none \
    --identifier "$BUNDLE_ID" --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"

echo "==> Done: $APP ($VERSION build $BUILD_NUMBER)"

if $RUN_AFTER; then
    pkill -x "$APP_NAME" 2>/dev/null || true
    open "$APP"
fi
