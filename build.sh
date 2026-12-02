#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
app="$PWD/build/Nemere.app"
mkdir -p "$app/Contents/MacOS" "$PWD/build/module-cache"

swiftc -swift-version 5 -O -module-cache-path "$PWD/build/module-cache" \
  -target "$(uname -m)-apple-macosx14.0" Sources/*.swift -o "$app/Contents/MacOS/Nemere"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.nemere.macos</string>
  <key>CFBundleName</key><string>Nemere</string>
  <key>CFBundleExecutable</key><string>Nemere</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.1</string>
  <key>CFBundleVersion</key><string>3</string>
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
