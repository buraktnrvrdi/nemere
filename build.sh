#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
app="$PWD/build/Nemere.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$PWD/build/module-cache"
cp Assets/nemere-mark.png "$app/Contents/Resources/nemere-mark.png"

sips -s format icns Assets/nemere-mark.png --out "$app/Contents/Resources/Nemere.icns" >/dev/null

swiftc -swift-version 5 -O -module-cache-path "$PWD/build/module-cache" \
  -target "$(uname -m)-apple-macosx14.0" Sources/*.swift -o "$app/Contents/MacOS/Nemere"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.nemere.macos</string>
  <key>CFBundleName</key><string>Nemere</string>
  <key>CFBundleIconFile</key><string>Nemere.icns</string>
  <key>CFBundleExecutable</key><string>Nemere</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.3.0</string>
  <key>CFBundleVersion</key><string>5</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$app"
printf 'Hazır: %s\n' "$app"
if [[ "${1:-}" == --open ]]; then
  open "$app"
fi
