#!/bin/bash
set -e

echo "Building Murmer with Swift Package Manager..."
swift build -c release

echo "Creating App Bundle..."
APP_DIR="Murmer.app"
MACOS_DIR="$APP_DIR/Contents/MacOS"
RESOURCES_DIR="$APP_DIR/Contents/Resources"

mkdir -p "$MACOS_DIR"
mkdir -p "$RESOURCES_DIR"

# Copy executable
cp .build/release/Murmer "$MACOS_DIR/"

# Create Info.plist
cat << 'EOF' > "$APP_DIR/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>Murmer</string>
    <key>CFBundleIdentifier</key>
    <string>com.murmer.app</string>
    <key>CFBundleName</key>
    <string>Murmer</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Murmer needs speech recognition to transcribe your voice.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Murmer needs access to the microphone to hear you.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Murmer needs to send keyboard events to type text.</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

# Sign the bundle. A stable Apple Development identity keeps the app's
# permission grants (Microphone, Speech Recognition, Accessibility) working
# across rebuilds; an ad-hoc signature would invalidate them every build.
# (277XRT4X93) pins the Elivate LLC cert (team 2Z6DVLGGRF) — the keychain
# also holds a DFH Training, LLC cert that must NOT be used for this app.
SIGN_ID="${MURMER_SIGN_ID:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development.*277XRT4X93/ {print $2; exit}')}"
if [ -n "$SIGN_ID" ]; then
    echo "Signing with: $SIGN_ID"
    codesign --force --sign "$SIGN_ID" "$APP_DIR"
else
    echo "WARNING: no Apple Development identity found; falling back to ad-hoc signing."
    echo "Permission grants will need to be re-approved after every rebuild."
    codesign --force --sign - "$APP_DIR"
fi

echo "App bundle created at $APP_DIR"
