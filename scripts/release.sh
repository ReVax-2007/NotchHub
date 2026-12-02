#!/bin/sh
# Builds a distributable dist/NotchHub-<version>.dmg.
#
# With a "Developer ID Application" certificate in the keychain the app and disk image are
# signed for distribution; with NOTARY_PROFILE set they are also notarized and stapled, so they
# open on any Mac without a Gatekeeper warning. Create the profile once with:
#   xcrun notarytool store-credentials notchhub --apple-id <id> --team-id <team>
# then run: NOTARY_PROFILE=notchhub scripts/release.sh
set -e
cd "$(dirname "$0")/.."
INSTALL=0 scripts/bundle.sh

APP=build/NotchHub.app
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
DEVELOPER_ID=$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Developer ID Application.*\)/\1/p' | head -1)
DMG="dist/NotchHub-$VERSION.dmg"

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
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
if [ -n "$NOTARY_PROFILE" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature --verbose "$DMG"
    echo "Built $DMG, signed and notarized"
else
    echo "Built $DMG, signed but not notarized (set NOTARY_PROFILE to notarize)"
fi
