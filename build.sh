#!/bin/sh
set -e
cd "$(dirname "$0")"
APP=build/ScrollFix.app
mkdir -p "$APP/Contents/MacOS"
swiftc -O -swift-version 5 main.swift settings.swift -o "$APP/Contents/MacOS/ScrollFix"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.scrollfix</string>
  <key>CFBundleName</key><string>ScrollFix</string>
  <key>CFBundleExecutable</key><string>ScrollFix</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
codesign --force --sign - "$APP"

# Install into Applications and relaunch.
DEST=/Applications/ScrollFix.app
pkill -x ScrollFix && while pgrep -x ScrollFix >/dev/null; do sleep 0.2; done || true
ditto "$APP" "$DEST"
rm -rf "$APP"
open "$DEST"
echo "OK: $DEST"
