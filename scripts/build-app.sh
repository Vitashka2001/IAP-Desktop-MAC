#!/usr/bin/env bash
# Збирає build/IAP Connect.app зі Swift Package (Xcode не потрібен, достатньо Command Line Tools).
#
#   scripts/build-app.sh            # release
#   scripts/build-app.sh debug      # debug
#   UNIVERSAL=1 scripts/build-app.sh # Apple Silicon + Intel
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
APP_NAME="IAP Connect"
EXECUTABLE="IAPConnect"
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

# UNIVERSAL=1 — один бінарник для Apple Silicon та Intel (для .dmg колегам).
ARCH_FLAGS=()
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
    ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

echo "==> swift build -c $CONFIG ${ARCH_FLAGS[*]:-}"
swift build -c "$CONFIG" --product "$EXECUTABLE" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"})"

APP="$ROOT/build/$APP_NAME.app"
echo "==> Пакую $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
if [[ "$CONFIG" == "release" ]]; then
    # Без налагоджувальних і локальних символів: інакше в бінарнику лишаються абсолютні шляхи
    # до вихідних файлів на машині збірки (зокрема ім'я користувача).
    strip -S -x "$APP/Contents/MacOS/$EXECUTABLE"
fi
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" \
    Resources/Info.plist > "$APP/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
fi
for lproj in Resources/*.lproj; do
    cp -R "$lproj" "$APP/Contents/Resources/"
done
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Стабільний локальний сертифікат (scripts/setup-signing.sh) — щоб доступ до Keychain
# не скидався після кожної збірки. Якщо його немає, підписуємо ad-hoc.
SIGNING_IDENTITY="IAP Connect Local Signing"
SIGNING_KEYCHAIN="$HOME/Library/Keychains/iapconnect-signing.keychain-db"
SIGNING_PASSWORD_SERVICE="io.github.vitashka2001.iapconnect.signing-keychain"

if [[ -f "$SIGNING_KEYCHAIN" ]] \
    && KEYCHAIN_PASSWORD="$(security find-generic-password -s "$SIGNING_PASSWORD_SERVICE" -w 2>/dev/null)"; then
    echo "==> Підпис сертифікатом «${SIGNING_IDENTITY}»"
    # Пароль передаємо через stdin, а не аргументом.
    UNLOCK_ERRORS="$(printf 'unlock-keychain -p %s "%s"\n' "$KEYCHAIN_PASSWORD" "$SIGNING_KEYCHAIN" | security -i 2>&1 >/dev/null || true)"
    unset KEYCHAIN_PASSWORD
    trap 'security lock-keychain "$SIGNING_KEYCHAIN" 2>/dev/null || true' EXIT
    if [[ -n "$UNLOCK_ERRORS" ]]; then
        # Не підписуємо ad-hoc мовчки: інакше зміниться підпис і скинеться доступ до Keychain.
        echo "Помилка: не вдалося розблокувати $SIGNING_KEYCHAIN" >&2
        echo "Перестворіть сертифікат: scripts/setup-signing.sh --remove && scripts/setup-signing.sh" >&2
        exit 1
    fi
    codesign --force --sign "$SIGNING_IDENTITY" --keychain "$SIGNING_KEYCHAIN" \
        --identifier io.github.vitashka2001.iapconnect --timestamp=none "$APP"
else
    echo "==> Ad-hoc підпис (для стабільного доступу до Keychain запустіть scripts/setup-signing.sh)"
    codesign --force --sign - --identifier io.github.vitashka2001.iapconnect --timestamp=none "$APP"
fi
codesign --verify --strict "$APP"

echo "Готово: $APP (версія $VERSION, збірка $BUILD_NUMBER, $(lipo -archs "$APP/Contents/MacOS/$EXECUTABLE"))"
