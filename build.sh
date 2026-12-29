#!/bin/bash
# Builds build/ClawdBuddy.app. To install it, run install.sh instead.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/ClawdBuddy.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp sprites/sprite*.png "$APP/Contents/Resources/"
ICONS=build/AppIcon.iconset
mkdir -p "$ICONS"
for s in 16 32 128 256 512; do
  sips -z $s $s icon.png --out "$ICONS/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) icon.png --out "$ICONS/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONS" -o "$APP/Contents/Resources/AppIcon.icns"
rm -r "$ICONS"
swiftc -O -swift-version 5 Sources/*.swift -o "$APP/Contents/MacOS/clawd-buddy"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.clawd-buddy</string>
<key>CFBundleName</key><string>Clawd Buddy</string>
<key>CFBundleExecutable</key><string>clawd-buddy</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - "$APP" 2>/dev/null
echo "Built $APP"
