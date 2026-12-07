#!/bin/zsh
# Builds the app and installs it into ~/Applications (registers the jlp-teacher-overlay:// URL scheme).
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build-app.sh "${1:-release}"
pkill -x JLPTeacherOverlay 2>/dev/null || true
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/JLP Teacher Overlay.app"
cp -R "build/JLP Teacher Overlay.app" "$HOME/Applications/"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/JLP Teacher Overlay.app"
echo "Installed: $HOME/Applications/JLP Teacher Overlay.app"
