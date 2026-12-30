#!/usr/bin/env bash
# Збирає build/IAP-Connect-<версія>.dmg для колег: універсальна програма (Apple Silicon + Intel),
# ярлик на «Програми» й коротка інструкція з установлення.
#
#   scripts/make-dmg.sh      (або make dmg)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="$(tr -d '[:space:]' < VERSION)"
APP="build/IAP Connect.app"
STAGING="build/dmg"
DMG="build/IAP-Connect-$VERSION.dmg"

UNIVERSAL=1 scripts/build-app.sh release

echo "==> Готую вміст образу"
rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
cat > "$STAGING/Як встановити — How to install.txt" <<TXT
IAP Connect $VERSION

УКРАЇНСЬКА

1. Перетягніть «IAP Connect» на ярлик «Applications» (Програми).
2. Програма не підписана сертифікатом Apple Developer, тому перший запуск macOS заблокує:
   • macOS 15 і новіші: відкрийте програму → у вікні попередження натисніть «Готово» →
     Системні параметри → Конфіденційність і безпека → унизу «Все одно відкрити» →
     підтвердіть паролем або Touch ID → ще раз «Все одно відкрити».
   • macOS 14: правий клік (Control-клік) на програмі в «Програмах» → «Відкрити» → «Відкрити».
   • Або в Терміналі:  xattr -dr com.apple.quarantine "/Applications/IAP Connect.app"
   Це потрібно лише один раз після кожного встановлення чи оновлення.
3. Далі програма сама покаже «Початок роботи»: кнопка «Встановити все потрібне» поставить
   Google Cloud CLI і FreeRDP, потім увійдіть у Google, оберіть проєкт і збережіть вхід у Windows.

Оновлення: завантажте новий .dmg і замініть програму в «Програмах».
Після оновлення macOS один раз попросить доступ до збереженого пароля в Keychain:
введіть пароль від Mac і натисніть «Дозволяти завжди».

ENGLISH

1. Drag “IAP Connect” onto the “Applications” shortcut.
2. The app is not signed with an Apple Developer certificate, so macOS blocks the first launch:
   • macOS 15 and later: open the app → click “Done” in the warning → System Settings →
     Privacy & Security → “Open Anyway” at the bottom → confirm with your password or
     Touch ID → “Open Anyway” again.
   • macOS 14: right-click (Control-click) the app in Applications → “Open” → “Open”.
   • Or in Terminal:  xattr -dr com.apple.quarantine "/Applications/IAP Connect.app"
   This is needed only once after each install or update.
3. The app then shows “Get Started”: “Install Everything Needed” installs Google Cloud CLI
   and FreeRDP; then sign in to Google, choose a project and save your Windows sign-in.

Updating: download the new .dmg and replace the app in Applications.
After an update macOS asks once for access to the saved password in Keychain:
enter your Mac password and click “Always Allow”.
TXT

# Розширені атрибути (provenance, quarantine тощо) з машини збірки в образ не потрібні.
xattr -cr "$STAGING"

echo "==> hdiutil create"
hdiutil create -volname "IAP Connect $VERSION" -srcfolder "$STAGING" \
    -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null
rm -rf "$STAGING"
hdiutil verify "$DMG" >/dev/null

echo "Готово: $DMG ($(du -h "$DMG" | cut -f1))"
echo "SHA-256: $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
