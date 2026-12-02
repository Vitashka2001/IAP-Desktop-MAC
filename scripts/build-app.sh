#!/usr/bin/env bash
# Збирає build/IAP Connect.app зі Swift Package (Xcode не потрібен, достатньо Command Line Tools).
#
#   scripts/build-app.sh            # release
#   scripts/build-app.sh debug      # debug
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
APP_NAME="IAP Connect"
EXECUTABLE="IAPConnect"
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG" --product "$EXECUTABLE"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="$ROOT/build/$APP_NAME.app"
echo "==> Пакую $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" \
    Resources/Info.plist > "$APP/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Ad-hoc підпис"
codesign --force --deep --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"

echo "Готово: $APP (версія $VERSION, збірка $BUILD_NUMBER)"
