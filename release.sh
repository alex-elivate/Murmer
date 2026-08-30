#!/bin/bash
# Builds, signs, notarizes, and packages Murmer for distribution outside the
# Mac App Store (Developer ID + notarization).
#
# One-time setup this script depends on:
#   1. A "Developer ID Application" certificate in the keychain
#      (Xcode -> Settings -> Accounts -> your team -> Manage Certificates -> +)
#   2. Notary credentials stored under the profile name below:
#      xcrun notarytool store-credentials murmer-notary \
#          --apple-id YOUR_APPLE_ID --team-id 2Z6DVLGGRF \
#          --password YOUR_APP_SPECIFIC_PASSWORD
#      (Generate the app-specific password at account.apple.com -> Sign-In and
#      Security -> App-Specific Passwords.)
set -euo pipefail

VERSION="${VERSION:-1.0}"
NOTARY_PROFILE="${NOTARY_PROFILE:-murmer-notary}"
APP_DIR="Murmer.app"
DIST_DIR="dist"

# --- Preflight -----------------------------------------------------------
# Pinned to Elivate LLC (2Z6DVLGGRF) — do not sign this app with the
# DFH Training, LLC team that also lives in this keychain. Other builders
# can point MURMER_DEV_ID at their own Developer ID identity.
DEV_ID="${MURMER_DEV_ID:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application.*2Z6DVLGGRF/ {print $2; exit}')}"
if [ -z "$DEV_ID" ]; then
    echo "ERROR: no 'Developer ID Application' certificate for team 2Z6DVLGGRF (Elivate LLC) in the keychain."
    echo "Create one in Xcode -> Settings -> Accounts -> Manage Certificates."
    exit 1
fi
if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    echo "ERROR: notary credentials not found for profile '$NOTARY_PROFILE'."
    echo "Run:  xcrun notarytool store-credentials $NOTARY_PROFILE \\"
    echo "          --apple-id YOUR_APPLE_ID --team-id 2Z6DVLGGRF \\"
    echo "          --password YOUR_APP_SPECIFIC_PASSWORD"
    exit 1
fi

# --- Build the bundle (reuses the dev build script's assembly) ------------
./build.sh

# Stamp the release version into the bundle.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_DIR/Contents/Info.plist"

# --- Sign for distribution ------------------------------------------------
echo "Signing with: $DEV_ID"
codesign --force --options runtime --timestamp \
    --entitlements Murmer.entitlements \
    --sign "$DEV_ID" "$APP_DIR"
codesign --verify --strict --verbose=2 "$APP_DIR"

# --- Notarize the app -----------------------------------------------------
mkdir -p "$DIST_DIR"
APP_ZIP="$DIST_DIR/Murmer-$VERSION.zip"
ditto -c -k --keepParent "$APP_DIR" "$APP_ZIP"

echo "Submitting app to Apple notary service (usually 1-5 minutes)..."
xcrun notarytool submit "$APP_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP_DIR"

# Rebuild the zip so it contains the stapled app.
ditto -c -k --keepParent "$APP_DIR" "$APP_ZIP"

# --- Build, sign, and notarize a DMG --------------------------------------
DMG="$DIST_DIR/Murmer-$VERSION.dmg"
RW_DMG="$DIST_DIR/Murmer-rw.dmg"
DMG_STAGE="$(mktemp -d)"
cp -R "$APP_DIR" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"
rm -f "$RW_DMG"
hdiutil create -volname "Murmer" -srcfolder "$DMG_STAGE" -ov -format UDRW -size 20m "$RW_DMG"
rm -rf "$DMG_STAGE"

# Lay out the classic drag-to-Applications window: fixed icon view, app on
# the left, Applications shortcut on the right. Scripting Finder needs a
# one-time Automation approval for the terminal running this script.
hdiutil attach "$RW_DMG" -readwrite -noverify -noautoopen
osascript <<'OSA'
tell application "Finder"
    tell disk "Murmer"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 200, 780, 500}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 110
        set text size of viewOptions to 13
        set position of item "Murmer.app" of container window to {150, 130}
        set position of item "Applications" of container window to {430, 130}
        update without registering applications
        delay 2
        close
    end tell
end tell
OSA
sync
hdiutil detach /Volumes/Murmer
rm -f "$DMG"
hdiutil convert "$RW_DMG" -format UDZO -o "$DMG"
rm -f "$RW_DMG"

codesign --force --timestamp --sign "$DEV_ID" "$DMG"
echo "Submitting DMG to Apple notary service..."
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"

# --- Verify like Gatekeeper would -----------------------------------------
spctl -a -t exec -vv "$APP_DIR"
spctl -a -t open --context context:primary-signature -vv "$DMG" || true

echo ""
echo "Done. Distributable artifacts:"
echo "  $DMG   (recommended: drag-to-Applications installer)"
echo "  $APP_ZIP"
