#!/bin/sh
# Builds SwiftUIDemo.app (ad-hoc signed) and SwiftUIDemo.zip in the layout GitHubReleaseUpdater expects.
# Usage: ./build-app.sh 1.0.0
set -eu
VERSION=${1:?usage: ./build-app.sh VERSION}
cd "$(dirname "$0")"
swift build -c release
OUT=build/SwiftUIDemo
APP=$OUT/SwiftUIDemo.app
rm -rf build
mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/SwiftUIDemo" "$APP/Contents/MacOS/SwiftUIDemo"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.m40jc001.swiftuidemo</string>
  <key>CFBundleName</key><string>SwiftUIDemo</string>
  <key>CFBundleExecutable</key><string>SwiftUIDemo</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
ditto -c -k --keepParent "$OUT" build/SwiftUIDemo.zip
echo "Built $APP and build/SwiftUIDemo.zip"
echo "Publish: gh release create swiftui-demo-v$VERSION build/SwiftUIDemo.zip"
