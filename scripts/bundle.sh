#!/bin/sh
# Builds NotchHub.app and installs it to ~/Applications. A real bundle is required: macOS ties
# Accessibility, Screen Recording, Automation and keychain permissions to the app's signature.
#
#   CONFIG=debug        include developer hooks (default: release)
#   SIGN_IDENTITY=...   codesign identity; default: the first "Developer ID Application",
#                       "Apple Development" or "NotchHub Local Signing" (scripts/make-local-cert.sh)
#                       certificate in the keychain, else ad-hoc. SIGN_IDENTITY=- forces ad-hoc,
#                       as CI releases are signed, even with a certificate in the keychain
#   VERSION=1.2.0       marketing version (default: the one in Resources/Info.plist)
#   INSTALL=0           build only, don't copy to ~/Applications
set -e
# The Command Line Tools for macOS 27 lack SwiftUI's macro plugins; Xcode has them.
if [ -z "$DEVELOPER_DIR" ] && [ -d /Applications/Xcode.app ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
cd "$(dirname "$0")/.."
CONFIG="${CONFIG:-release}"
swift build -c "$CONFIG"

APP=build/NotchHub.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp ".build/$CONFIG/NotchHub" "$APP/Contents/MacOS/NotchHub"
cp ".build/$CONFIG/libNowPlayingBridge.dylib" "$APP/Contents/Frameworks/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

PLIST="$APP/Contents/Info.plist"
[ -n "$VERSION" ] && /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(date +%Y%m%d%H%M)" "$PLIST"

SIGN_IDENTITY=$(scripts/signing-identity.sh)

# Hardened runtime in every build, so a local build behaves like a notarized one.
# Nested code is signed first, then the app seals it.
BRIDGE="$APP/Contents/Frameworks/libNowPlayingBridge.dylib"
if [ -n "$SIGN_IDENTITY" ] && [ "$SIGN_IDENTITY" != "-" ]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$BRIDGE"
    codesign --force --options runtime --timestamp --entitlements Resources/NotchHub.entitlements \
        --sign "$SIGN_IDENTITY" "$APP"
    echo "Signed with $SIGN_IDENTITY"
else
    codesign --force --options runtime --timestamp=none --sign - "$BRIDGE"
    # Ad-hoc signatures default to a cdhash requirement, so every rebuild would look like a new
    # app and lose its permissions. Pinning the requirement to the bundle identifier keeps them.
    codesign --force --options runtime --timestamp=none --entitlements Resources/NotchHub.entitlements \
        --sign - -r='designated => identifier "dev.notchhub.NotchHub"' "$APP"
    echo "Signed ad-hoc (no signing certificate in the keychain)"
fi
codesign --verify --strict "$APP"
echo "Built $APP ($(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$PLIST"))"

[ "$INSTALL" = 0 ] && exit 0
# One installed copy, so Spotlight and Launchpad always open the latest build.
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/NotchHub.app"
cp -R "$APP" "$HOME/Applications/NotchHub.app"
echo "Installed ~/Applications/NotchHub.app"
