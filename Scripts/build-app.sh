#!/bin/bash
# Builds build/Mac Seam.app with only the Command Line Tools (no Xcode needed).
#
#   Scripts/build-app.sh                              signs with "Mac Seam Dev" (Scripts/make-dev-cert.sh) if present
#   SIGN_IDENTITY="My Cert" Scripts/build-app.sh      signs with a certificate from your keychain
#
# macOS ties the Accessibility permission to the signature. Ad-hoc signatures change on every build, so a stable
# certificate is what keeps the permission working across rebuilds.
set -euo pipefail

cd "$(dirname "$0")/.."
APP="build/Mac Seam.app"
BUNDLE_ID="com.whalephisher.MacSeam"

swift build -c release --product MacSeam

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/MacSeam" "$APP/Contents/MacOS/MacSeam"
cp "Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Mac Seam</string>
    <key>CFBundleDisplayName</key><string>Mac Seam</string>
    <key>CFBundleExecutable</key><string>MacSeam</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>0.1.1</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 whalephisher. MIT License.</string>
</dict>
</plist>
EOF

DEV_KC="$HOME/Library/Application Support/MacSeam-dev/signing.keychain-db"
if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP"
elif [ -f "$DEV_KC" ]; then
    security unlock-keychain -p macseam-dev "$DEV_KC"
    codesign --force --keychain "$DEV_KC" --sign "Mac Seam Dev" --identifier "$BUNDLE_ID" "$APP"
else
    echo "warning: ad-hoc signing. Accessibility permission will reset on every rebuild. Run Scripts/make-dev-cert.sh once to fix."
    codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
fi
echo "Built $APP"
