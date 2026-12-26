#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "Building DeskJanitorApp (release)..."
swift build --disable-sandbox -c release

APP_DIR="$ROOT_DIR/build/DeskJanitor.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"

BIN_PATH="$(swift build --disable-sandbox -c release --show-bin-path)/DeskJanitorApp"
cp "$BIN_PATH" "$MACOS_DIR/DeskJanitorApp"
chmod +x "$MACOS_DIR/DeskJanitorApp"

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>DeskJanitorApp</string>
    <key>CFBundleIdentifier</key>
    <string>com.deskjanitor.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DeskJanitor</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSDesktopFolderUsageDescription</key>
    <string>DeskJanitor watches Desktop to organize screenshots, PDFs, and installers according to your rules.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>DeskJanitor watches Downloads to organize screenshots, PDFs, and installers according to your rules.</string>
</dict>
</plist>
EOF

echo "Built app bundle: $APP_DIR"
