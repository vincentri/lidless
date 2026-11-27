#!/bin/bash
# Builds dist/Lidless.app (universal), dist/Lidless.zip, dist/install.sh, dist/SHA256SUMS.
# Usage: scripts/bundle.sh [version]
set -euo pipefail
VERSION="${1:-0.0.0}"
cd "$(dirname "$0")/.."

ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"
BIN=$(swift build -c release "${ARCHS[@]}" --show-bin-path)

rm -rf dist && mkdir -p dist
APP=dist/Lidless.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Lidless" "$APP/Contents/MacOS/Lidless"
cp "$BIN/lidless-helper" "$APP/Contents/Resources/lidless-helper"
for b in "$APP/Contents/MacOS/Lidless" "$APP/Contents/Resources/lidless-helper"; do
  [[ "$(lipo -archs "$b")" == *arm64* && "$(lipo -archs "$b")" == *x86_64* ]] || { echo "not universal: $b" >&2; exit 1; }
done
cp install.sh "$APP/Contents/Resources/install.sh"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>io.github.vincentri.lidless</string>
  <key>CFBundleName</key><string>Lidless</string>
  <key>CFBundleExecutable</key><string>Lidless</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleIconFile</key><string>AppIcon</string>
</dict>
</plist>
EOF

# Ad-hoc signing: required on Apple Silicon, no Apple account needed.
codesign --force --sign - --identifier io.github.vincentri.lidless.helper "$APP/Contents/Resources/lidless-helper"
codesign --force --sign - "$APP"

ditto -c -k --keepParent "$APP" dist/Lidless.zip
cp install.sh dist/install.sh
(cd dist && shasum -a 256 Lidless.zip install.sh > SHA256SUMS)
echo "Built $APP ($VERSION)"
