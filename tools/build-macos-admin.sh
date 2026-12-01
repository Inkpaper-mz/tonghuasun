#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -n "s/^const VERSION = '\([^']*\)';/\1/p" server/src/config.js)"
ARCH="$(uname -m)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
APP="$TEMP_DIR/同花损管理器.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist
swiftc -O -parse-as-library -swift-version 5 -target "$ARCH-apple-macos12.0" \
    -framework Cocoa -framework SwiftUI -framework WebKit tools/macos-admin/main.swift \
    -o "$APP/Contents/MacOS/TongHuaSunAdmin"
if [[ -f dist/同花损.app/Contents/Resources/icon.icns ]]; then
    cp dist/同花损.app/Contents/Resources/icon.icns "$APP/Contents/Resources/icon.icns"
fi
cp LICENSE "$APP/Contents/Resources/LICENSE"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleName</key><string>同花损管理器</string>
    <key>CFBundleDisplayName</key><string>同花损管理器</string>
    <key>CFBundleExecutable</key><string>TongHuaSunAdmin</string>
    <key>CFBundleIdentifier</key><string>com.tonghuakui.admin</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>icon</string>
    <key>LSMinimumSystemVersion</key><string>12.0</string>
    <key>NSAppTransportSecurity</key><dict>
        <key>NSAllowsArbitraryLoadsInWebContent</key><true/>
        <key>NSAllowsLocalNetworking</key><true/>
    </dict>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
ditto -c -k --keepParent "$APP" "$TEMP_DIR/admin.zip"
mv "$TEMP_DIR/admin.zip" "dist/TongHuaSun-Admin-macos-$ARCH-$VERSION.zip"
