#!/bin/zsh
# Builds "JLP Teacher Overlay.app" into ./build with the Command Line Tools (no Xcode needed).
#   scripts/build-app.sh            release build
#   scripts/build-app.sh debug      debug build
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
swift build -c "$CONFIG" --product JLPTeacherOverlay
BIN=$(swift build -c "$CONFIG" --show-bin-path)/JLPTeacherOverlay
APP="build/JLP Teacher Overlay.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/JLPTeacherOverlay"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# Ad-hoc signature (no Developer ID on this Mac). The hardened runtime needs the camera entitlement.
codesign --force --sign - --options runtime --entitlements Resources/JLPTeacherOverlay.entitlements "$APP"
codesign --verify --strict "$APP"
echo "Built: $APP"
