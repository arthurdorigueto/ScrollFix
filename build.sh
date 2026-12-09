#!/bin/sh
# Builds ScrollFix.app (universal, macOS 13+), installs it into /Applications and
# launches it. With INSTALL=0 it only builds, leaving the app in build/.
set -e
cd "$(dirname "$0")"
VERSION=${VERSION:-$(git describe --tags --abbrev=0 2>/dev/null || echo 0.0.0)}
VERSION=${VERSION#v}
APP=build/ScrollFix.app
mkdir -p "$APP/Contents/MacOS"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" main.swift settings.swift -o "build/ScrollFix-$arch"
done
lipo -create build/ScrollFix-arm64 build/ScrollFix-x86_64 -output "$APP/Contents/MacOS/ScrollFix"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.scrollfix</string>
  <key>CFBundleName</key><string>ScrollFix</string>
  <key>CFBundleExecutable</key><string>ScrollFix</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
# A stable certificate keeps the Accessibility permission across rebuilds.
# Without an "Apple Development" identity, fall back to ad-hoc signing.
IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$APP"

if [ "${INSTALL:-1}" = 0 ]; then
  echo "OK: $APP ($VERSION)"
  exit 0
fi

# Install into Applications and relaunch.
DEST=/Applications/ScrollFix.app
pkill -x ScrollFix && while pgrep -x ScrollFix >/dev/null; do sleep 0.2; done || true
ditto "$APP" "$DEST"
rm -rf "$APP"
open "$DEST"
echo "OK: $DEST"
