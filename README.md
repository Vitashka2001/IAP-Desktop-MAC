<p align="center">
  <img src="docs/images/icon.png" width="96" height="96" alt="">
</p>

<h1 align="center">IAP Connect</h1>

<p align="center">
  Нативна macOS-програма для RDP до Windows-ВМ у Google Cloud через Identity-Aware Proxy.
  <br>
  <b>Українська</b> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="Без залежностей" src="https://img.shields.io/badge/залежності-0-brightgreen">
  <a href="LICENSE"><img alt="Ліцензія MIT" src="https://img.shields.io/badge/ліцензія-MIT-blue"></a>
</p>

<p align="center">
  <img src="docs/images/main_uk.png" width="820" alt="Головне вікно IAP Connect">
</p>

IAP Connect запускає `gcloud compute start-iap-tunnel` як дочірній процес, сам обирає вільний локальний
порт і відкриває RDP-клієнт (FreeRDP або Microsoft Windows App) на `127.0.0.1:<порт>`. ВМ не потрібна
зовнішня IP-адреса, а відкривати RDP в інтернет не треба: доступ контролюють IAM і IAP.

## Зміст

- [Можливості](#можливості)
- [Початок роботи](#початок-роботи)
- [Що має налаштувати адміністратор GCP](#що-має-налаштувати-адміністратор-gcp)
- [Як часто доведеться входити в Google знову](#як-часто-доведеться-входити-в-google-знову)
- [Використання](#використання)
- [Безпека](#безпека)
- [Розв'язання проблем](#розвязання-проблем)
- [Розробка](#розробка)
- [Ліцензія](#ліцензія)

## Можливості

- **Початок роботи** при першому запуску: ставить gcloud і FreeRDP **однією кнопкою** (за потреби й Homebrew),
  веде через вхід у Google і вибір проєкту та зберігає вхід у Windows. Виконані кроки позначаються самі.
- Автопошук `gcloud` (`/opt/homebrew/bin`, `/usr/local/bin`, `~/google-cloud-sdk/bin`) або власний шлях.
- Вхід через `gcloud auth login`, перемикання між акаунтами, **попередження про прострочений вхід**
  (банер «Увійти знову», підстрибування іконки в Dock).
- Вибір проєкту зі списку або за ID, список ВМ зі статусом, зоною, ОС і пошуком (⌘F).
- IAP-тунель тільки на `127.0.0.1`, вільний порт від 13389, **автоперепідключення** (1, 2, 5, 10 с…,
  до 30 спроб поспіль), кілька тунелів до різних ВМ одночасно, лічильник на іконці в Dock.
- Два RDP-клієнти:
  - **FreeRDP** (`sdl-freerdp`, рекомендовано) — зі справжнім автовходом: пароль із Keychain передається через stdin,
    у `ps` його не видно. Якщо пароля немає або сервер його відхилив — власне вікно входу;
  - **Windows App** від Microsoft — через тимчасовий `.rdp` (без пароля, видаляється за 30 с).
- Налаштування для кожної ВМ: облікові дані, роздільність, глибина кольору, звук, мікрофон, буфер обміну,
  папка, принтери, NLA тощо. Паролі — тільки в macOS Keychain.
- **Відкрити RDP** ⇄ **Закрити RDP**: закриває і тунель, і клієнт. Закрили вікно RDP самі — тунель теж закриється.
- Журнал подій із фільтрами, копіюванням і збереженням у файл; дубль у `~/Library/Logs/IAPConnect/`.
- Українська та англійська мови (за системною мовою або вибором у Налаштуваннях).
- Жодних сторонніх залежностей: лише системні фреймворки. Збирається без Xcode.

## Початок роботи

Потрібні Mac з macOS 14 або новішою та акаунт Google, якому
[дали доступ до проєкту](#що-має-налаштувати-адміністратор-gcp). Усе інше програма допоможе встановити.

### 1. Встановіть IAP Connect

1. Завантажте `IAP-Connect-<версія>.dmg` зі сторінки
   [**Releases**](https://github.com/Vitashka2001/IAP-Desktop-MAC/releases/latest).
2. Відкрийте `.dmg` і перетягніть **IAP Connect** на ярлик **Applications**.
3. **Дозвольте перший запуск.** Програма не підписана сертифікатом Apple Developer і не нотаризована,
   тому macOS її спершу заблокує з повідомленням, що не може перевірити розробника. Це очікувано:

   | macOS | Що зробити |
   |---|---|
   | 15 Sequoia і новіші | Відкрийте програму → у вікні попередження **Готово** → **Системні параметри → Конфіденційність і безпека** → унизу, біля «IAP Connect заблоковано…», **Все одно відкрити** → підтвердіть паролем або Touch ID → ще раз **Все одно відкрити**. |
   | 14 Sonoma | Правий клік (Control-клік) на програмі в «Програмах» → **Відкрити** → **Відкрити**. |
   | будь-яка, через Термінал | `xattr -dr com.apple.quarantine "/Applications/IAP Connect.app"` |

   Дозвіл потрібен один раз після кожного встановлення чи оновлення.

<details>
<summary>Навіщо ці дозволи і чи безпечно це</summary>

macOS (Gatekeeper) без зайвих запитань відкриває лише програми, підписані сертифікатом Apple Developer
і перевірені Apple (нотаризація, 99 $ на рік). IAP Connect поширюється без них, тому після завантаження
з інтернету macOS ставить на неї позначку карантину й просить явного дозволу. Програму можна перевірити:
код відкритий, а `.dmg` збирається командою `make dmg` з цього репозиторію.
</details>

### 2. Встановіть решту однією кнопкою

Під час першого запуску відкриється екран **Початок роботи**. Натисніть **Встановити все потрібне**:

<p align="center">
  <img src="docs/images/start_uk.png" width="760" alt="«Початок роботи»: кнопка «Встановити все потрібне»">
</p>

- **Google Cloud CLI** — офіційна утиліта Google: вхід, список ВМ, тунелі.
- **FreeRDP** — рекомендований RDP-клієнт: сам входить у Windows зі збереженим паролем.
- **Windows App** від Microsoft — необов'язкова альтернатива з App Store; пароль у ній доведеться вводити самому.

Хід встановлення видно тут же, його можна скасувати. Якщо щось піде не так, програма пояснить причину
й запропонує спробувати ще раз.

<p align="center">
  <img src="docs/images/install_uk.png" width="760" alt="Хід встановлення">
</p>

> **Немає [Homebrew](https://brew.sh)?** Програми ставляться через нього. На Apple Silicon IAP Connect завантажить
> офіційний `Homebrew.pkg`, перевірить його підпис і відкриє інсталятор; на Intel — відкриє офіційний скрипт
> у Терміналі. Пройдіть інсталятор (потрібен пароль адміністратора Mac), далі все продовжиться само.

### 3. Увійдіть у Google й оберіть проєкт

1. Натисніть **Увійти через браузер** і увійдіть акаунтом, якому видано доступ до проєкту з ВМ.
2. Оберіть проєкт зі списку або введіть його ID, як у Google Cloud Console.

### 4. Збережіть вхід у Windows

Оберіть ВМ, введіть логін і пароль Windows та натисніть **Зберегти й відкрити RDP**. Пароль зберігається лише
в Keychain цього Mac, і надалі FreeRDP входитиме сам.

<p align="center">
  <img src="docs/images/login_uk.png" width="760" alt="Збереження входу у Windows">
</p>

- Не знаєте пароля? У Google Cloud Console відкрийте ВМ і натисніть **Set Windows password**.
- Крок можна пропустити (**Перейти до ВМ**) — тоді IAP Connect запитає пароль під час підключення.
- Коли macOS уперше спитає доступ до Keychain, введіть **пароль від Mac** і натисніть **Дозволяти завжди**.
  Після кожного оновлення програми цей запит з'явиться ще раз.

### 5. Підключайтеся

Далі досить обрати ВМ ліворуч і натиснути **Відкрити RDP** (⌘↩). Повернутися до кроків можна кнопкою
**Початок роботи** внизу бічної панелі. Поруч — версія програми: натисніть її, щоб побачити, що змінилося.

**Оновлення:** завантажте новий `.dmg` і замініть програму в «Програмах».

### Інші способи

<details>
<summary>Встановити gcloud і FreeRDP вручну</summary>

```bash
brew install --cask gcloud-cli
brew install freerdp
```

gcloud без Homebrew:

```bash
curl -fsSLO https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-darwin-arm.tar.gz
tar -xzf google-cloud-cli-darwin-arm.tar.gz -C ~
~/google-cloud-sdk/install.sh --install-python true --usage-reporting false --path-update true
```

`--install-python true` ставить сумісний Python (gcloud потребує 3.10+; системний Python 3.9 не підходить).
Для Intel-Mac замініть `darwin-arm` на `darwin-x86_64`.
</details>

<details>
<summary>Зібрати IAP Connect з коду</summary>

Потрібні Command Line Tools зі Swift 6 (`xcode-select --install`), Xcode **не** потрібен.

```bash
git clone https://github.com/Vitashka2001/IAP-Desktop-MAC.git
cd IAP-Desktop-MAC
make signing   # один раз: локальний сертифікат, щоб macOS пам'ятала доступ до Keychain (необов'язково)
make install   # збирає release-версію і копіює її в /Applications
open /Applications/"IAP Connect.app"
```

Програма зібрана на вашому Mac, тож Gatekeeper її не блокує (вона не завантажена з інтернету).
Про `make signing` — у розділі [Розробка](#підпис-і-доступ-до-keychain).
`make dmg` збирає `build/IAP-Connect-<версія>.dmg` для колег.
</details>

## Що має налаштувати адміністратор GCP

Один раз на проєкт (або попросіть адміністратора):

```bash
PROJECT=my-project-123456
USER_EMAIL=you@example.com

# Доступ до тунелю IAP і перегляд ВМ
gcloud projects add-iam-policy-binding "$PROJECT" \
  --member="user:$USER_EMAIL" --role="roles/iap.tunnelResourceAccessor"
gcloud projects add-iam-policy-binding "$PROJECT" \
  --member="user:$USER_EMAIL" --role="roles/compute.viewer"

# Пускати RDP тільки з адрес IAP
gcloud compute firewall-rules create allow-rdp-from-iap --project="$PROJECT" \
  --network=default --direction=INGRESS --action=allow \
  --rules=tcp:3389 --source-ranges=35.235.240.0/20
```

Роль тунелю можна видати й на окрему ВМ, а не на весь проєкт. Детальніше:
[IAP TCP forwarding](https://cloud.google.com/iap/docs/using-tcp-forwarding).

## Як часто доведеться входити в Google знову

- **Токен доступу** живе годину, але gcloud оновлює його сам — нічого робити не треба.
- **Сам вхід** (`gcloud auth login`) зазвичай діє місяцями. Він закінчується раніше, якщо:
  - адміністратор Google Workspace / Cloud Identity увімкнув
    [Google Cloud session control](https://support.google.com/a/answer/9368756) — тоді вхід діє заданий час
    (від 1 до 24 годин);
  - змінено пароль, доступ відкликано, або акаунтом не користувалися ~6 місяців.

Що робить IAP Connect:

- кожні 10 хвилин і щоразу, коли ви повертаєтеся у вікно, тихо перевіряє вхід
  (`gcloud auth print-access-token --format=none` — токен нікуди не виводиться);
- також розпізнає прострочений вхід у будь-якій помилці gcloud і у виводі тунелів;
- щойно вхід прострочено — **оранжевий банер «Потрібно увійти в Google знову»** з кнопкою «Увійти знову»,
  та сама кнопка в футері акаунта, запис у журналі й підстрибування іконки в Dock.

<p align="center">
  <img src="docs/images/reauth_uk.png" width="720" alt="Банер повторного входу">
</p>

Уже відкриті RDP-сесії можуть працювати до розриву з'єднання, але нові тунелі без повторного входу не відкриються.

## Використання

- **Відкрити RDP** (⌘↩) — піднімає тунель і запускає клієнт, обраний для ВМ.
- **Тільки тунель** (⌥⌘↩) — тунель без клієнта; **Скопіювати адресу** дає `127.0.0.1:<порт>` для іншого клієнта.
- **Закрити RDP** (⇧⌘W) — закриває клієнт (вікно FreeRDP або всю Windows App, якщо в ній немає інших наших сесій)
  і тунель. **Закрити тунель** — лише процес gcloud.
- Вкладка **Налаштування підключення** — параметри вибраної ВМ, **Зберегти** (⌘S).
  Порожнє поле пароля означає «не змінювати збережений».
- ⌘F — пошук ВМ, ⌘R — оновити список, ⌃⌘S — бічна панель, ⌘, — налаштування (шляхи, мова).

## Безпека

- Паролі зберігаються **тільки** в macOS Keychain (service `io.github.vitashka2001.iapconnect.rdp`,
  account `проєкт/ВМ/користувач`) і ніколи не пишуться у файли, журнал чи `.rdp`.
- FreeRDP отримує всі аргументи через stdin (`/args-from:stdin`): у списку процесів видно лише
  `sdl-freerdp /args-from:stdin`.
- Тимчасові `.rdp` — у `$TMPDIR/IAPConnect/<uuid>/` з правами 0700/0600, без пароля; видаляються за 30 с,
  під час виходу й під час наступного запуску.
- Налаштування — `~/Library/Application Support/IAPConnect/` (`preferences.json`, `connections.json`, права 0600).
- Тунель слухає тільки `127.0.0.1`. Перевірка входу не виводить токен навіть у пам'ять програми.
- `authentication level:i:0` у `.rdp`: клієнт підключається до `127.0.0.1`, тож ім'я в сертифікаті ВМ
  ніколи б не збіглося. Кінцеву точку автентифікує IAP (TLS до Google + IAM).

Повідомити про вразливість — [SECURITY.md](SECURITY.md).

## Розв'язання проблем

| Симптом | Причина й рішення |
|---|---|
| «gcloud не запускається: потрібен Python 3.10+» | `~/google-cloud-sdk/install.sh --install-python true` або встановіть через Homebrew. |
| Тунель: `4033: not authorized` | Немає ролі `roles/iap.tunnelResourceAccessor`. |
| Тунель: `4003: failed to connect to backend` | ВМ вимкнена або файрвол не пускає `35.235.240.0/20` на 3389. |
| Список ВМ: `Required 'compute.instances.list' permission` | Немає ролі `roles/compute.viewer` або хибний ID проєкту. |
| «Не вдалося перевірити розробника» / «IAP Connect заблоковано» | Програма з `.dmg` не нотаризована — див. [Встановіть IAP Connect](#1-встановіть-iap-connect), пункт 3. |
| Після оновлення програми macOS питає доступ до Keychain | Підпис змінився — натисніть **Завжди дозволяти** один раз. |
| Кнопка «Встановити» завершується помилкою | **Скопіювати вивід** дає повний вивід brew; ті самі команди є у «Встановити вручну». |
| Windows App просить пароль | macOS не дозволяє передати пароль через `.rdp`. Для автовходу оберіть FreeRDP. |

Детальний журнал: фільтр **Усе (з виводом gcloud)** у журналі подій, або
`IAPCONNECT_LOG_STDERR=1 /Applications/"IAP Connect.app"/Contents/MacOS/IAPConnect`.

## Розробка

```bash
make test          # тести (Swift Testing)
make test-freerdp  # перевірка аргументів на справжньому sdl-freerdp (~20 с)
make app           # build/IAP Connect.app (release)
make run           # debug-збірка + запуск
make install       # копіює .app в /Applications (INSTALL_DIR=… — інша тека)
make dmg           # build/IAP-Connect-<версія>.dmg: Apple Silicon + Intel, з інструкцією всередині
```

### Структура

```
Sources/IAPConnect/
├── App/        точка входу, AppDelegate (завершення тунелів), AppState, мова, демо-режим
├── Setup/      встановлення gcloud і FreeRDP через Homebrew, інсталятор Homebrew
├── GCloud/     пошук gcloud, запуск процесів, моделі JSON, розбір помилок
├── Tunnel/     IAPTunnel (процес + стан), TunnelManager, PortAllocator, розбір stderr
├── RDP/        генерація .rdp і запуск Windows App; аргументи, пошук і сесії FreeRDP
├── Settings/   ConnectionSettings (по ВМ), AppPreferences, JSON-сховище, Keychain
├── Logging/    журнал подій
└── UI/         SwiftUI-представлення (зокрема «Початок роботи»)
Tests/IAPConnectTests/   модульні тести + інтеграційні тести тунелю з фейковим gcloud
Resources/en.lproj/      англійська локалізація
scripts/                 збірка .app, локальний сертифікат, генерація іконки
```

### Підпис і доступ до Keychain

macOS прив'язує дозвіл на читання пароля з Keychain до підпису програми. Ad-hoc підпис змінюється
з кожною збіркою. `make signing` (`scripts/setup-signing.sh`) один раз створює самопідписаний сертифікат
«IAP Connect Local Signing» в окремому keychain; після цього `make app` підписує ним програму.
Для несистемних сертифікатів macOS однаково прив'язує доступ до хешу коду, тож після кожного оновлення
буде **один** запит Keychain. Стан: `scripts/setup-signing.sh --status`, видалення: `--remove`.

### Без Xcode

У SDK macOS 27 атрибут `@State` реалізований як макрос, плагіна якого немає в Command Line Tools,
тому стан представлень оголошується явно:

```swift
private let draftState = State(initialValue: "")
private var draft: String {
    get { draftState.wrappedValue }
    nonmutating set { draftState.wrappedValue = newValue }
}
// прив'язка: draftState.projectedValue
```

З тієї ж причини немає `#Preview`. `Package.swift` явно підключає плагін `TestingMacros`, якщо Swift Build
його не передає.

### Локалізація

Рядки в коді — українською в `String(localized: "…")`; український текст і є ключем. Переклади —
у `Resources/en.lproj/Localizable.strings`. Інтерполяції: `String` → `%@`, `Int` → `%lld`,
`Int32` → `%d`. Порти передавайте як `String(port)`, інакше з'явиться роздільник тисяч («13 389»). `LocalizationTests` перевіряє, що переклад є і специфікатори збігаються.
Перевірити англійську: `"build/IAP Connect.app/Contents/MacOS/IAPConnect" -AppleLanguages "(en)"`.

### Debug-збірка

| Змінна середовища | Дія |
|---|---|
| `IAPCONNECT_DEBUG_GCLOUD=/шлях/до/gcloud` | демо-режим: інший gcloud; справжні налаштування й Keychain не чіпаються (решта змінних — у `DemoMode.swift`) |
| `IAPCONNECT_DEBUG_APPEARANCE=dark` | темна тема |
| `IAPCONNECT_DEBUG_FORCE_HOVER=1` | показати всі ефекти наведення |
| `IAPCONNECT_DEBUG_HOOKS=1` | керування через distributed notifications (див. `IAPConnectApp.swift`) |

Скріншоти в README зроблені в демо-режимі з вигаданими даними.

Історія змін — [CHANGELOG.md](CHANGELOG.md), початкова специфікація — [SPEC.md](SPEC.md).

## Ліцензія

[MIT](LICENSE) © 2026 Vitashka2001.

IAP Connect — незалежний проєкт і не пов'язаний із Google чи Microsoft. Google Cloud, Identity-Aware Proxy
та Windows — торгові марки відповідних власників.
