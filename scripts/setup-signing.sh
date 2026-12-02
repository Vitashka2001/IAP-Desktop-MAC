#!/usr/bin/env bash
# Один раз створює локальний самопідписаний сертифікат для підпису IAP Connect.
#
# Навіщо: macOS прив'язує доступ до паролів у Keychain до підпису програми. Ad-hoc підпис
# змінюється з кожною збіркою, тож після кожного оновлення з'являвся б запит «Дозволити доступ».
# Зі стабільним сертифікатом «Завжди дозволяти» запам'ятовується назавжди.
#
# Що робить:
#   - генерує ключ і сертифікат (CN="IAP Connect Local Signing", тільки codeSigning, 10 років);
#   - кладе їх в окремий keychain ~/Library/Keychains/iapconnect-signing.keychain-db
#     з випадковим паролем (login keychain не змінюється, крім одного запису нижче);
#   - зберігає пароль цього keychain у login keychain (service io.github.vitashka2001.iapconnect.signing-keychain),
#     щоб scripts/build-app.sh міг підписувати без діалогів;
#   - тимчасові файли з ключем видаляються одразу.
# Довіру до сертифіката налаштовувати не потрібно: codesign і Keychain перевіряють відбиток сертифіката.
#
#   scripts/setup-signing.sh            # створити (якщо ще немає)
#   scripts/setup-signing.sh --status   # показати стан
#   scripts/setup-signing.sh --remove   # видалити сертифікат і keychain
set -euo pipefail

IDENTITY="IAP Connect Local Signing"
KEYCHAIN="$HOME/Library/Keychains/iapconnect-signing.keychain-db"
PASSWORD_SERVICE="io.github.vitashka2001.iapconnect.signing-keychain"

have_identity() {
    [[ -f "$KEYCHAIN" ]] && security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "\"$IDENTITY\""
}

case "${1:-}" in
    --status)
        if have_identity; then
            echo "Налаштовано: $KEYCHAIN"
            security find-identity -p codesigning "$KEYCHAIN" | grep "\"$IDENTITY\""
        else
            echo "Не налаштовано. Запустіть: scripts/setup-signing.sh"
        fi
        exit 0
        ;;
    --remove)
        security delete-keychain "$KEYCHAIN" 2>/dev/null && echo "Видалено $KEYCHAIN" || echo "Keychain не знайдено"
        security delete-generic-password -s "$PASSWORD_SERVICE" >/dev/null 2>&1 && echo "Видалено пароль з login keychain" || true
        exit 0
        ;;
    "") ;;
    *)
        echo "Невідомий параметр: $1" >&2
        exit 2
        ;;
esac

if have_identity; then
    echo "Сертифікат «${IDENTITY}» уже налаштовано ($KEYCHAIN)."
    exit 0
fi

umask 077
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $IDENTITY
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

echo "==> Генерую ключ і сертифікат"
openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null

# Паролі не передаються аргументами (їх видно в ps): openssl читає з env, security — команди зі stdin.
export P12_PASSWORD="$(openssl rand -hex 24)"
KEYCHAIN_PASSWORD="$(openssl rand -hex 24)"
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$IDENTITY" \
    -out "$TMP/identity.p12" -passout env:P12_PASSWORD
rm -f "$TMP/key.pem"

echo "==> Створюю окремий keychain"
security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || rm -f "$KEYCHAIN"
security -i >/dev/null <<EOF
create-keychain -p $KEYCHAIN_PASSWORD "$KEYCHAIN"
unlock-keychain -p $KEYCHAIN_PASSWORD "$KEYCHAIN"
import "$TMP/identity.p12" -k "$KEYCHAIN" -P $P12_PASSWORD -T /usr/bin/codesign
set-key-partition-list -S apple-tool:,apple: -s -k $KEYCHAIN_PASSWORD "$KEYCHAIN"
EOF
# Без автоблокування за часом; build-app.sh сам блокує keychain після підпису.
security set-keychain-settings "$KEYCHAIN"
unset P12_PASSWORD

echo "==> Зберігаю пароль keychain у login keychain"
security delete-generic-password -s "$PASSWORD_SERVICE" >/dev/null 2>&1 || true
security -i >/dev/null <<EOF
add-generic-password -a "$USER" -s $PASSWORD_SERVICE -l "IAP Connect signing keychain" -T /usr/bin/security -w $KEYCHAIN_PASSWORD
EOF
unset KEYCHAIN_PASSWORD

security lock-keychain "$KEYCHAIN"

# Перевіряємо повний цикл, як його виконуватиме build-app.sh: пароль із login keychain → розблокування.
echo "==> Перевіряю розблокування збереженим паролем"
STORED_PASSWORD="$(security find-generic-password -s "$PASSWORD_SERVICE" -w)"
UNLOCK_ERRORS="$(printf 'unlock-keychain -p %s "%s"\n' "$STORED_PASSWORD" "$KEYCHAIN" | security -i 2>&1 >/dev/null || true)"
unset STORED_PASSWORD
security lock-keychain "$KEYCHAIN"
if [[ -n "$UNLOCK_ERRORS" ]]; then
    echo "Помилка: збережений пароль не розблоковує $KEYCHAIN" >&2
    echo "Спробуйте: scripts/setup-signing.sh --remove && scripts/setup-signing.sh" >&2
    exit 1
fi

if ! have_identity; then
    echo "Помилка: сертифікат не з'явився в $KEYCHAIN" >&2
    exit 1
fi
echo
security find-identity -p codesigning "$KEYCHAIN" | grep "\"$IDENTITY\""
echo "Готово. Позначка CSSMERR_TP_NOT_TRUSTED очікувана і не заважає."
echo "Тепер make app підписуватиме програму цим сертифікатом."
