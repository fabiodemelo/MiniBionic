#!/bin/zsh
# Builds Mini Bionic.app and installs it in ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

swift test
swift build -c release

APP="build/Mini Bionic.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/MiniBionic "$APP/Contents/MacOS/MiniBionic"
cp Support/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

DEST="$HOME/Applications/Mini Bionic.app"
mkdir -p "$HOME/Applications"
pkill -x MiniBionic || true
rm -rf "$DEST"
cp -R "$APP" "$DEST"
open "$DEST"
echo "Installed: $DEST"
