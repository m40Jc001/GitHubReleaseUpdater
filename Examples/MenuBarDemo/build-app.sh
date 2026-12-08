#!/bin/sh
# Builds MenuBarDemo.app (ad-hoc signed) and MenuBarDemo.zip in the layout GitHubReleaseUpdater expects.
# Usage: ./build-app.sh 1.0.0
set -eu
VERSION=${1:?usage: ./build-app.sh VERSION}
cd "$(dirname "$0")"
swift build -c release
OUT=build/MenuBarDemo
APP=$OUT/MenuBarDemo.app
rm -rf build
mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/MenuBarDemo" "$APP/Contents/MacOS/MenuBarDemo"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.m40jc001.menubardemo</string>
  <key>CFBundleName</key><string>MenuBarDemo</string>
  <key>CFBundleExecutable</key><string>MenuBarDemo</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
ditto -c -k --keepParent "$OUT" build/MenuBarDemo.zip
echo "Built $APP and build/MenuBarDemo.zip"
echo "Publish: gh release create demo-v$VERSION build/MenuBarDemo.zip"
