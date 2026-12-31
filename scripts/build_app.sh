#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/ArcDrop.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
INSTALL_APP="/Applications/ArcDrop.app"

INSTALL=false
if [[ "${1:-}" == "--install" ]]; then
  INSTALL=true
fi

cd "$ROOT_DIR"

if [[ -f "$ROOT_DIR/Resources/AppIcon.png" && ! -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  echo "Generating Resources/AppIcon.icns..."
  swift "$ROOT_DIR/scripts/make_icns.swift" "$ROOT_DIR/Resources/AppIcon.png" "$ROOT_DIR/Resources/AppIcon.icns"
fi

echo "Building ArcDrop (release)..."
swift build -c release

echo "Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$ROOT_DIR/.build/release/ArcDrop" "$MACOS_DIR/ArcDrop"
chmod +x "$MACOS_DIR/ArcDrop"

if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>ArcDrop</string>
    <key>CFBundleExecutable</key>
    <string>ArcDrop</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.arcdrop.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>ArcDrop</string>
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
</dict>
</plist>
PLIST

echo "Ad-hoc signing $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"

if [[ "$INSTALL" == true ]]; then
  echo "Installing to $INSTALL_APP..."
  pkill -x ArcDrop || true
  rm -rf "$INSTALL_APP"
  cp -R "$APP_BUNDLE" "$INSTALL_APP"
  rm -rf "$APP_BUNDLE"
  touch "$INSTALL_APP"
  echo "Installed: $INSTALL_APP (removed duplicate bundle from dist/)"
else
  echo "Packaged: $APP_BUNDLE"
fi
