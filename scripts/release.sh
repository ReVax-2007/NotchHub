#!/bin/sh
# Builds a distributable dist/NotchHub-<version>.dmg.
#
# With a "Developer ID Application" certificate in the keychain the app and disk image are
# signed for distribution; with NOTARY_PROFILE set they are also notarized and stapled, so they
# open on any Mac without a Gatekeeper warning. Create the profile once with:
#   xcrun notarytool store-credentials notchhub --apple-id <id> --team-id <team>
# then run: NOTARY_PROFILE=notchhub scripts/release.sh
# In CI, use an App Store Connect API key instead: NOTARY_KEY (the .p8 contents), NOTARY_KEY_ID
# and NOTARY_ISSUER.
set -e
# The Command Line Tools for macOS 27 lack SwiftUI's macro plugins; Xcode has them.
if [ -z "$DEVELOPER_DIR" ] && [ -d /Applications/Xcode.app ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
cd "$(dirname "$0")/.."
INSTALL=0 scripts/bundle.sh

APP=build/NotchHub.app
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
DEVELOPER_ID=$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Developer ID Application.*\)/\1/p' | head -1)
DMG="dist/NotchHub-$VERSION.dmg"

STAGE=$(mktemp -d)
KEYFILE=$(mktemp)
trap 'rm -rf "$STAGE" "$KEYFILE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
rm -f "$DMG"
hdiutil create -quiet -volname "NotchHub $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"

if [ -z "$DEVELOPER_ID" ]; then
    echo "Built $DMG, not signed for distribution (no Developer ID certificate)."
    echo "Other Macs will block it: right-click the app and choose Open the first time."
    exit 0
fi

codesign --force --timestamp --sign "$DEVELOPER_ID" "$DMG"
if [ -n "$NOTARY_PROFILE" ] || [ -n "$NOTARY_KEY_ID" ]; then
    if [ -n "$NOTARY_PROFILE" ]; then
        xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    else
        printf '%s\n' "$NOTARY_KEY" > "$KEYFILE"
        xcrun notarytool submit "$DMG" --key "$KEYFILE" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" --wait
    fi
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature --verbose "$DMG"
    echo "Built $DMG, signed and notarized"
else
    echo "Built $DMG, signed but not notarized (set NOTARY_PROFILE or NOTARY_KEY_ID to notarize)"
fi
