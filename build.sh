#!/bin/bash
# Builds build/EngFix.app. A real signing identity keeps the Accessibility permission across rebuilds.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=build/EngFix.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp "$(swift build -c release --show-bin-path)/EngFix" "$APP/Contents/MacOS/EngFix"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.engfix.app</string>
<key>CFBundleName</key><string>EngFix</string>
<key>CFBundleExecutable</key><string>EngFix</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSServices</key><array><dict>
  <key>NSMenuItem</key><dict><key>default</key><string>Sửa tiếng Anh với EngFix</string></dict>
  <key>NSMessage</key><string>checkText</string>
  <key>NSPortName</key><string>EngFix</string>
  <key>NSSendTypes</key><array><string>NSStringPboardType</string><string>public.utf8-plain-text</string></array>
  <key>NSRequiredContext</key><dict/>
</dict></array>
<key>CFBundleIconFile</key><string>AppIcon</string>
</dict></plist>
P
IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/ {print $2; exit}')
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP"
echo "Built $PWD/$APP"

# ./build.sh install: move it to /Applications and relaunch.
if [ "${1:-}" = install ]; then
  pkill -f "EngFix.app/Contents/MacOS/EngFix" && sleep 1 || true
  rm -rf /Applications/EngFix.app
  mv "$APP" /Applications/
  open /Applications/EngFix.app
  /System/Library/CoreServices/pbs -update  # refresh the right-click Services menu
  echo "Installed /Applications/EngFix.app"
fi
