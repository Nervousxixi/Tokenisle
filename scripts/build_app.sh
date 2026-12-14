#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# Single source of truth for the version: the VERSION file at the project root.
VERSION_FILE="$ROOT_DIR/VERSION"
if [ ! -f "$VERSION_FILE" ]; then
    echo "error: $VERSION_FILE is missing" >&2
    exit 1
fi
APP_VERSION="$(grep -m1 -v '^[[:space:]]*$' "$VERSION_FILE" | tr -d '[:space:]')"
if ! [[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "error: VERSION must look like X.Y.Z, got '$APP_VERSION'" >&2
    exit 1
fi
# The in-app fallback (used only without a bundle, e.g. `swift run`) must match VERSION.
FALLBACK_FILE="$ROOT_DIR/Sources/FocusIslandCore/Models/AppVersion.swift"
FALLBACK_VERSION="$(sed -n 's/.*static let fallback = "\([^"]*\)".*/\1/p' "$FALLBACK_FILE" | head -n 1)"
if [ "$FALLBACK_VERSION" != "$APP_VERSION" ]; then
    echo "error: AppVersion.fallback ($FALLBACK_VERSION) does not match VERSION ($APP_VERSION)" >&2
    exit 1
fi
echo "Version: $APP_VERSION"

echo "Building Tokenisle (Release)..."
swift build -c release

BUILT_BINARY="$ROOT_DIR/.build/release/Tokenisle"
if ! grep -q -a "api2.cursor.sh" "$BUILT_BINARY"; then
    echo "error: built binary is missing expected Grok Bot support; run 'swift package clean' and build again" >&2
    exit 1
fi

APP_DIR="$ROOT_DIR/build/Tokenisle.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$ROOT_DIR/.build/release/Tokenisle" "$APP_DIR/Contents/MacOS/Tokenisle"
chmod +x "$APP_DIR/Contents/MacOS/Tokenisle"

# App icon: optional, so a checkout without Resources/AppIcon.icns still builds (generic icon).
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
else
    echo "warning: Resources/AppIcon.icns not found; the app is built without its icon" >&2
fi

cat > "$APP_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hans</string>
        <string>zh-Hant</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>Tokenisle</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.nervousxixi.Tokenisle</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Tokenisle</string>
    <key>CFBundleDisplayName</key>
    <string>Tokenisle</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSPrefersDisplaySafeAreaCompatibilityMode</key>
    <false/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

plutil -lint "$APP_DIR/Contents/Info.plist"
PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DIR/Contents/Info.plist")"
if [ "$PLIST_VERSION" != "$APP_VERSION" ]; then
    echo "error: Info.plist version ($PLIST_VERSION) does not match VERSION ($APP_VERSION)" >&2
    exit 1
fi
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --verbose "$APP_DIR"

echo "Done: $APP_DIR"
