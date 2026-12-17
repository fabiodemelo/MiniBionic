#!/bin/zsh
# Builds a signed, notarized and stapled Mini Bionic disk image into dist/.
#
#   ./release.sh
#
# Needs a "Developer ID Application" certificate in the keychain and an App Store
# Connect API key for notarization. Set these in .env (gitignored) or the shell:
#   APPLE_API_ISSUER   issuer ID from App Store Connect › Users and Access › Integrations
#   APPLE_API_KEY      key ID (the AuthKey_<id>.p8 file name)
#   APPLE_API_KEY_PATH path to that .p8 file (default ~/.appstoreconnect/private_keys/AuthKey_<id>.p8)
#   SIGN_IDENTITY      default "Developer ID Application"
set -euo pipefail
cd "$(dirname "$0")"
[[ -f .env ]] && { set -a; source .env; set +a; }

: "${APPLE_API_ISSUER:?set APPLE_API_ISSUER (see the top of release.sh)}"
: "${APPLE_API_KEY:?set APPLE_API_KEY (see the top of release.sh)}"
APPLE_API_KEY_PATH="${APPLE_API_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$APPLE_API_KEY.p8}"
SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Support/Info.plist)
APP="build/Mini Bionic.app"
DMG="dist/MiniBionic-$VERSION.dmg"

notarize() {
  xcrun notarytool submit "$1" --key "$APPLE_API_KEY_PATH" --key-id "$APPLE_API_KEY" \
    --issuer "$APPLE_API_ISSUER" --wait --timeout 30m
}

echo "== Test and build $VERSION (Apple silicon + Intel)"
swift test
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/MiniBionic"

echo "== Assemble app"
rm -rf build dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist build/icon
cp "$BIN" "$APP/Contents/MacOS/MiniBionic"
cp Support/Info.plist "$APP/Contents/Info.plist"
"$BIN" --snapshot build/icon >/dev/null 2>&1 || true
ICONSET=build/AppIcon.iconset && mkdir -p $ICONSET
for size in 16 32 128 256 512; do
  sips -z $size $size build/icon/AppIcon-1024.png --out $ICONSET/icon_${size}x${size}.png >/dev/null
  sips -z $((size * 2)) $((size * 2)) build/icon/AppIcon-1024.png --out $ICONSET/icon_${size}x${size}@2x.png >/dev/null
done
iconutil -c icns $ICONSET -o "$APP/Contents/Resources/AppIcon.icns"

echo "== Sign (hardened runtime) and notarize the app"
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"
ditto -c -k --keepParent "$APP" build/MiniBionic.zip
notarize build/MiniBionic.zip
xcrun stapler staple "$APP"

echo "== Disk image"
STAGE=build/dmg && mkdir -p $STAGE
cp -R "$APP" $STAGE/ && ln -s /Applications $STAGE/Applications
hdiutil create -volname "Mini Bionic" -srcfolder $STAGE -ov -format UDZO "$DMG" >/dev/null
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"
# Remove the staging copy so Spotlight never offers a second Mini Bionic to open.
rm -rf "$STAGE"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"
spctl --assess --type execute --verbose "$APP"

# A copy with a fixed name, so README links to releases/latest/download/MiniBionic.dmg always work.
cp "$DMG" dist/MiniBionic.dmg
shasum -a 256 "$DMG" | tee "$DMG.sha256"
echo "Ready: $DMG (signed, notarized, stapled)"
