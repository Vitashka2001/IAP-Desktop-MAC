# Безпека / Security

## Повідомити про вразливість

Будь ласка, **не створюйте публічний issue** для вразливостей. Скористайтеся
[приватним повідомленням про вразливість](../../security/advisories/new) на GitHub
(вкладка **Security → Report a vulnerability**). Ми відповімо якомога швидше.

## Reporting a vulnerability

Please **do not open a public issue** for security problems. Use GitHub's
[private vulnerability reporting](../../security/advisories/new)
(**Security → Report a vulnerability**). We will respond as soon as possible.

## Модель загроз / Threat model

- Паролі RDP — тільки в macOS Keychain; ніколи у файлах, журналі, `.rdp` чи аргументах процесів.
  RDP passwords live only in the macOS Keychain — never in files, logs, `.rdp` files or process arguments.
- Автентифікацію в Google повністю виконує `gcloud`; IAP Connect не бачить і не зберігає токени.
  Google authentication is handled entirely by `gcloud`; IAP Connect never sees or stores tokens.
- Тунелі слухають лише `127.0.0.1`. Tunnels listen on `127.0.0.1` only.
- Будь-який локальний процес того самого користувача може під'єднатися до відкритого локального порту
  тунелю — так само, як із `gcloud compute start-iap-tunnel`. RDP-сервер однаково вимагає вхід.
  Any local process of the same user can connect to an open local tunnel port — the same as with
  `gcloud compute start-iap-tunnel`. The RDP server still requires sign-in.
