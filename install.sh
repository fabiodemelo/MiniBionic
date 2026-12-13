#!/bin/bash
# Installs or updates Mini Bionic from the latest GitHub release.
#
#   curl -fsSL https://raw.githubusercontent.com/fabiodemelo/MiniBionic/main/install.sh | bash
#
# Downloads the notarized disk image, checks it is signed by demelos LLC and
# accepted by Gatekeeper, copies Mini Bionic into Applications and opens it.
# Options (environment variables):
#   MINIBIONIC_DIR=<folder>   install somewhere else (default: where it already is, else /Applications)
#   MINIBIONIC_NO_OPEN=1      don't open the app afterwards
set -euo pipefail

REPO="fabiodemelo/MiniBionic"
DMG_URL="https://github.com/$REPO/releases/latest/download/MiniBionic.dmg"
TEAM_ID="8V6DT796JV"
APP_NAME="Mini Bionic.app"

say() { printf '\033[1m==>\033[0m %s\n' "$*"; }
fail() { printf '\033[31mError:\033[0m %s\n' "$*" >&2; exit 1; }

[[ "$(uname)" == "Darwin" ]] || fail "Mini Bionic is a macOS app."
major=$(sw_vers -productVersion | cut -d. -f1)
(( major >= 14 )) || fail "Mini Bionic needs macOS 14 or later (this Mac has $(sw_vers -productVersion))."
[[ -d "/Applications/Bionic.app" || -d "$HOME/Applications/Bionic.app" ]] ||
  say "Note: Bionic isn't installed yet. Get it from https://lmstudio.ai/bionic: Mini Bionic needs it."

# Install where it already is, so updates replace the right copy.
if [[ -n "${MINIBIONIC_DIR:-}" ]]; then
  dest="$MINIBIONIC_DIR"
elif [[ -d "$HOME/Applications/$APP_NAME" ]]; then
  dest="$HOME/Applications"
else
  dest="/Applications"
fi
mkdir -p "$dest" 2>/dev/null || true
[[ -w "$dest" ]] || { [[ -n "${MINIBIONIC_DIR:-}" ]] && fail "Can't write to $dest."; dest="$HOME/Applications"; mkdir -p "$dest"; }

work=$(mktemp -d)
mount="$work/mount"
cleanup() { hdiutil detach "$mount" -quiet -force 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

say "Downloading the latest Mini Bionic"
curl -fL --progress-bar -o "$work/MiniBionic.dmg" "$DMG_URL" || fail "Download failed: $DMG_URL"

say "Checking the signature"
mkdir -p "$mount"
hdiutil attach "$work/MiniBionic.dmg" -nobrowse -readonly -quiet -mountpoint "$mount" || fail "Couldn't open the disk image."
app="$mount/$APP_NAME"
[[ -d "$app" ]] || fail "The disk image doesn't contain $APP_NAME."
codesign --verify --deep --strict "$app" 2>/dev/null || fail "The app's signature is broken. Not installing."
signature=$(codesign -dv "$app" 2>&1 || true)
[[ "$signature" == *"TeamIdentifier=$TEAM_ID"* ]] || fail "The app isn't signed by demelos LLC. Not installing."
spctl --assess --type execute "$app" 2>/dev/null || fail "Gatekeeper rejected the app (not notarized). Not installing."
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")

say "Installing Mini Bionic $version in $dest"
pkill -x MiniBionic 2>/dev/null && sleep 1 || true
rm -rf "$dest/$APP_NAME"
ditto "$app" "$dest/$APP_NAME"

if [[ -z "${MINIBIONIC_NO_OPEN:-}" ]]; then
  open "$dest/$APP_NAME"
  say "Done. Mini Bionic $version is running: look for its icon in the menu bar."
else
  say "Done. Mini Bionic $version is in $dest."
fi
