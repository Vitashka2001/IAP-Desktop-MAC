# IAP Connect

Нативна macOS-програма для RDP-підключень до Windows-серверів у Google Cloud через
**Identity-Aware Proxy (TCP forwarding)**: аналог IAP Desktop для Mac.

Програма запускає `gcloud compute start-iap-tunnel` як дочірній процес, автоматично обирає
вільний локальний порт і відкриває RDP-клієнт (Microsoft Windows App або FreeRDP) на `127.0.0.1:<порт>`.

> Статус: **етап 4** — усі етапи специфікації реалізовано. Див. [дорожню карту](#дорожня-карта).

## Можливості

- Автопошук `gcloud` (`/opt/homebrew/bin`, `/usr/local/bin`, `~/google-cloud-sdk/bin`), шлях можна вказати вручну.
- Активний акаунт gcloud, вхід через `gcloud auth login`, перемикання між акаунтами.
- Вибір проєкту (зі списку або ввести ID вручну), список ВМ зі статусом, зоною та ОС.
- IAP-тунель: вільний порт від 13389, слухає тільки 127.0.0.1. Готовність визначається
  за stderr gcloud («Listening on port») з резервною TCP-перевіркою і таймаутом.
- **Автоперепідключення:** якщо процес тунелю впав після підключення, він перезапускається на тому самому
  порту з затримками 1, 2, 5, 10 с (далі по 10 с, до 30 спроб поспіль). Лічильник перепідключень видно в UI.
- Кілька тунелів до різних ВМ одночасно, розділ «Активні тунелі» в бічній панелі (зокрема з інших проєктів),
  кількість активних тунелів на іконці в Dock.
- Під час виходу з програми програма просить підтвердження, якщо є активні тунелі, і завершує всі процеси gcloud
  (також на SIGTERM/SIGINT/SIGHUP). Тунелі, що лишилися після аварійного завершення, прибираються під час наступного запуску.
- Запуск **Windows App** через тимчасовий `.rdp` (без пароля, права 0600, видаляється після запуску).
- Налаштування підключення окремо для кожної ВМ (вкладка «Налаштування підключення»): облікові дані,
  автовхід, таймаут, порт, роздільність, глибина кольору, панель підключення, звук, мікрофон, буфер обміну,
  папка, принтери, поєднання клавіш Windows, NLA, автоперепідключення.
- Паролі зберігаються тільки в macOS Keychain (ключ: проєкт/ВМ/користувач).
- **FreeRDP** (`sdl-freerdp` з Homebrew) зі справжнім автовходом. Усі аргументи, включно з паролем,
  передаються через stdin (`/args-from:stdin`), тому в `ps` видно тільки `sdl-freerdp /args-from:stdin`.
  Помилки входу (невірний пароль, заблокований акаунт, NLA) пояснюються в журналі.
  Якщо пароль не збережено або сервер його відхилив, IAP Connect показує власне вікно входу
  (з опцією «Запам'ятати пароль у Keychain») замість стандартного діалогу FreeRDP.
- Кнопка **Відкрити RDP** після запуску стає **Закрити RDP**: закриває тунель і клієнт — вікно FreeRDP
  або всю Windows App (якщо через неї не відкриті інші наші ВМ). Якщо закрити вікно FreeRDP чи вийти
  з Windows App самому, тунель теж закривається.
- Журнал подій з часом: фільтр (події / усе з виводом gcloud / тільки проблеми), копіювання, збереження у файл.
  Журнал також пишеться в `~/Library/Logs/IAPConnect/iapconnect.log` (ротація при 5 МБ).
- Пошук ВМ (⌘F, Esc — очистити), гарячі клавіші: ⌘R — оновити, ⌘↩ — відкрити RDP, ⌥⌘↩ — тільки тунель, ⇧⌘W — закрити RDP / тунель.
- Ефекти наведення: кнопки при наведенні курсора відкидають м'яку тінь.
- Журнал унизу вікна можна розтягнути за розділювач (подвійний клік — типова висота).
- **Мови інтерфейсу:** українська та англійська. За замовчуванням — як у системі; змінити можна
  в Налаштуваннях (⌘,) → «Мова», після чого програма пропонує перезапуск.
- Якщо вхід gcloud прострочено (наприклад, через політику сесій Google Workspace), у футері акаунта
  з'являється кнопка **Увійти знову**.

## Вимоги

- macOS 14 Sonoma або новіша.
- [Google Cloud CLI](https://cloud.google.com/sdk/docs/install) з Python 3.10+.
- Роль **IAP-secured Tunnel User** (`roles/iap.tunnelResourceAccessor`) на проєкт або ВМ.
- Правило файрволу GCP, що пускає `35.235.240.0/20` на TCP 3389.
- [Windows App](https://apps.apple.com/app/windows-app/id1295203466) від Microsoft (бекенд за замовчуванням)
  та/або FreeRDP: `brew install freerdp` (використовується `sdl-freerdp`, XQuartz не потрібен).
- Для збірки: Command Line Tools (`xcode-select --install`) зі Swift 6. Xcode **не** потрібен.

### Встановлення gcloud без Homebrew

```bash
curl -fsSLO https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-darwin-arm.tar.gz
tar -xzf google-cloud-cli-darwin-arm.tar.gz -C ~
~/google-cloud-sdk/install.sh --install-python true --usage-reporting false --path-update true
```

`--install-python true` ставить сумісний Python (потрібен пароль sudo). Системний Python 3.9 gcloud уже не підтримує.

## Збірка та запуск

```bash
make signing     # один раз: локальний сертифікат для стабільного підпису (див. нижче)
make test        # тести (Swift Testing)
make test-freerdp # перевірка аргументів на справжньому sdl-freerdp (~20 с)
make app         # build/IAP Connect.app (release)
make run         # debug-збірка + запуск
make install     # копіює .app в ~/Applications
```

Або напряму: `swift build`, `swift test`, `scripts/build-app.sh`.

### Підпис і доступ до Keychain

macOS прив'язує дозвіл на читання пароля з Keychain до підпису програми. Ad-hoc підпис змінюється
з кожною збіркою, тому після кожного оновлення знову з'являвся б запит доступу.
`make signing` (`scripts/setup-signing.sh`) один раз створює самопідписаний сертифікат
«IAP Connect Local Signing» в окремому keychain `~/Library/Keychains/iapconnect-signing.keychain-db`
(пароль до нього лежить у login keychain). Після цього `make app` підписує програму цим сертифікатом,
і «Завжди дозволяти» в діалозі Keychain запам'ятовується назавжди. Налаштовувати довіру до сертифіката
не потрібно. Стан: `scripts/setup-signing.sh --status`, видалення: `--remove`.
Без сертифіката збірка підписується ad-hoc.

### Діагностика

```bash
IAPCONNECT_LOG_STDERR=1 "build/IAP Connect.app/Contents/MacOS/IAPConnect"
```

дублює журнал подій у термінал.

## Використання

1. Запустіть програму. Якщо gcloud не знайдено, вкажіть шлях у **Налаштуваннях** (⌘,).
2. Внизу бічної панелі натисніть **Увійти**: відкриється браузер для `gcloud auth login`.
3. Оберіть проєкт у меню (˅) або введіть його ID і натисніть Enter.
4. Оберіть ВМ і натисніть **Відкрити RDP**. Програма підніме тунель і відкриє Windows App.
   **Тільки тунель** відкриває тунель без клієнта (наприклад, щоб підключитися вручну до `127.0.0.1:<порт>`).
5. **Закрити RDP** закриває тунель і RDP-клієнт; **Закрити тунель** зупиняє тільки процес gcloud.
   Для FreeRDP при першому читанні пароля macOS спитає дозвіл на доступ до Keychain: натисніть **Завжди дозволяти**.
6. Вкладка **Налаштування підключення** задає параметри для вибраної ВМ, кнопка **Зберегти** (⌘S) їх застосовує.
   Порожнє поле пароля означає «не змінювати збережений».

## Безпека

- Паролі ніколи не пишуться у файли налаштувань і в `.rdp`. Вони зберігаються тільки в macOS Keychain:
  generic password, service `io.github.vitashka2001.iapconnect.rdp`, account `проєкт/ВМ/користувач`.
  У «Keychain Access» записи називаються «IAP Connect — <ВМ> (<користувач>)».
- Налаштування: `~/Library/Application Support/IAPConnect/` — `preferences.json` і `connections.json` (права 0600).
  Пошкоджений `connections.json` не перезаписується: його буде збережено як `connections.broken-<час>.json`.
- Тимчасові `.rdp`: `$TMPDIR/IAPConnect/<uuid>/` (0700/0600). Видаляються через 30 с після запуску, під час виходу та під час наступного старту.
- Тунель слухає тільки `127.0.0.1`.
- `authentication level:i:0` у `.rdp`: RDP-клієнт підключається до `127.0.0.1`, тож ім'я в сертифікаті
  ВМ ніколи не збіглося б. Кінцеву точку вже автентифікує IAP (TLS до Google + IAM).

## Структура

```
Sources/IAPConnect/
├── App/        точка входу, AppDelegate (завершення тунелів), AppState
├── GCloud/     пошук gcloud, запуск процесів, моделі JSON, розбір помилок
├── Tunnel/     IAPTunnel (процес + стан), TunnelManager, PortAllocator, розбір stderr
├── RDP/        генерація .rdp і запуск Windows App; аргументи, пошук і сесії FreeRDP
├── Settings/   ConnectionSettings (по ВМ), AppPreferences, JSON-сховище
├── Logging/    журнал подій
└── UI/         SwiftUI-представлення
Tests/IAPConnectTests/   модульні тести + інтеграційні тести тунелю з фейковим gcloud
Resources/en.lproj/      англійська локалізація (Localizable.strings)
scripts/build-app.sh     збірка .app без Xcode
scripts/setup-signing.sh локальний сертифікат для стабільного підпису
scripts/make-icon.swift  генерація Resources/AppIcon.icns
```

### Примітка для розробки без Xcode

У SDK macOS 27 атрибут `@State` у SwiftUI реалізований як макрос (`SwiftUIMacros`), плагіна якого немає
в Command Line Tools. Тому в цьому проєкті стан представлень оголошується явно:

```swift
private let draftState = State(initialValue: "")
private var draft: String {
    get { draftState.wrappedValue }
    nonmutating set { draftState.wrappedValue = newValue }
}
// прив'язка: draftState.projectedValue
```

З тієї ж причини не використовується `#Preview`. `@Observable`, `@Bindable` і `@Environment` працюють як звичайно.

### Локалізація

Усі рядки інтерфейсу й журналу написані українською й обгорнуті в `String(localized: "…")` — український
текст і є ключем. Переклади — у `Resources/en.lproj/Localizable.strings`. Інтерполяції стають специфікаторами:
`String` → `%@`, `Int` → `%lld`, `UInt16` (порт) → `%u`, `Int32` (код виходу) → `%d`. Тест
`LocalizationTests` перевіряє, що кожен рядок без інтерполяції має переклад і що специфікатори збігаються.
Перевірити англійську без зміни системної мови:
`"build/IAP Connect.app/Contents/MacOS/IAPConnect" -AppleLanguages "(en)"`.
Під `swift run` і в тестах бандла немає, тому там завжди українська.

Друга особливість CLT: система збірки Swift Build час від часу не передає компілятору плагін `TestingMacros`,
і тести падають з оманливою помилкою «plugin for module 'TestingMacros' not found» у випадковому файлі.
`Package.swift` явно підключає цей плагін (`-load-plugin-library`), якщо файл існує. З Xcode прапорець не додається.

## Дорожня карта

- [x] **Етап 1 — MVP:** gcloud, акаунт, список ВМ, старт/стоп тунелю, `.rdp` і Windows App.
- [x] **Етап 2:** налаштування підключення для кожної ВМ + Keychain.
- [x] **Етап 3:** бекенд FreeRDP з автологіном.
- [x] **Етап 4:** автоперепідключення тунелю, розширений журнал, кілька тунелів, полірування UI.

Повна специфікація: [SPEC.md](SPEC.md).

---

© 2026 Vitashka2001.
