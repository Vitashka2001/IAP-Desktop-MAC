# Задача: macOS-програма для RDP через Google Cloud IAP (аналог IAP Desktop)

Спілкуйся зі мною українською. Перед великими архітектурними рішеннями коротко пропонуй варіанти і чекай мого підтвердження. Почни з плану структури проєкту, потім реалізуй MVP.

## Контекст
Я сисадмін. Є Windows Server у GCP (проєкт `my-gcp-project`, ВМ `win-server-01`), доступний тільки через Identity-Aware Proxy (TCP forwarding). На Windows для цього використовують IAP Desktop. Мені потрібен аналог для мого Mac, для особистого користування. Назва робоча — IAP Connect (не використовувати назву IAP Desktop).

Передумови вже виконані: встановлений gcloud CLI, у мого акаунта є роль IAP-secured Tunnel User, файрвол GCP пускає 35.235.240.0/20 на 3389.

## Стек
- Swift + SwiftUI, macOS 14+, звичайна віконна програма (menu bar НЕ потрібен).
- Без сторонніх залежностей, крім системних фреймворків, якщо можна обійтися.
- Тунель і список ВМ: через виклик gcloud CLI як дочірнього процесу (Process). Власну реалізацію протоколу IAP не робимо на першому етапі.

## Функціонал

### 1. gcloud і акаунт
- Знайти gcloud: GUI-програми не мають PATH з шелу, тож перевіряти /opt/homebrew/bin, /usr/local/bin, ~/google-cloud-sdk/bin і дозволити вказати шлях вручну в налаштуваннях.
- Показувати активний акаунт (`gcloud auth list --format=json`), кнопка «Увійти», яка запускає `gcloud auth login`.

### 2. Список ВМ
- Вибір проєкту (`gcloud projects list --format=json`), список ВМ (`gcloud compute instances list --format=json`): назва, зона, статус, ОС.
- Бічна панель зі списком, кнопка «Оновити».

### 3. IAP-тунель
- `gcloud compute start-iap-tunnel <VM> <port> --local-host-port=localhost:<free_port> --zone <zone> --project <project>`.
- Вільний локальний порт обирати автоматично (починаючи з 13389), слухати тільки 127.0.0.1.
- Готовність тунелю: парсити stderr («Listening on port») і/або TCP-перевіркою порту, з таймаутом (Connection timeout з налаштувань).
- Автоперепідключення: якщо процес тунелю впав — перезапуск з експоненційною затримкою (1, 2, 5, 10 с), лічильник перепідключень в UI.
- Кнопки «Відкрити RDP» і «Закрити тунель». При виході з програми — коректно вбивати всі процеси тунелів.
- Кілька тунелів до різних ВМ одночасно.

### 4. Запуск RDP — два бекенди (вибір у налаштуваннях ВМ)
A. Windows App (Microsoft, bundle id com.microsoft.rdc.macos): генерувати тимчасовий .rdp на localhost:<port> і відкривати через NSWorkspace. Пароль у .rdp НЕ писати (на macOS не працює). Тимчасовий файл видаляти після запуску.
B. FreeRDP (Homebrew `freerdp`, бінарник sdl-freerdp або xfreerdp): запуск з параметрами /v:localhost:<port> /u /d /p — справжній автологін. Пароль брати з Keychain і передавати так, щоб він не світився у списку процесів, наскільки це можливо (наприклад, через stdin або /from-stdin, якщо підтримується). Якщо FreeRDP не встановлений — показати підказку `brew install freerdp`.

### 5. Налаштування підключення (окремо для кожної ВМ)
Взяти найважливіше з IAP Desktop:
- Windows credentials: Username, Password (тільки macOS Keychain, ніколи в plaintext), Domain.
- Automatic logon: увімк/вимк (для FreeRDP передавати пароль; для Windows App тільки підставляти логін).
- Connection timeout (секунди), Server port (за замовчуванням 3389).
- Display resolution: на весь екран / підлаштовувати під вікно / фіксована (ширина×висота). Color depth: 16/24/32 біт.
- Connection bar: показувати / автоприховування.
- Audio playback: на цьому комп'ютері / на сервері / вимкнено. Microphone: передавати / ні.
- Clipboard: share / ні. Drives: не передавати / передавати вибрану папку. Printers: ні / так.
- Windows shortcuts: тільки на весь екран / завжди / ніколи.
- Network level authentication: увімк (за замовчуванням).
- Auto-reconnect тунелю: увімк (за замовчуванням).
Відповідні ключі .rdp: username:s:, screen mode id:i:, desktopwidth/desktopheight, dynamic resolution:i:, session bpp:i:, displayconnectionbar:i:, audiomode:i:, audiocapturemode:i:, redirectclipboard:i:, drivestoredirect:s:, redirectprinters:i:, keyboardhook:i:, enablecredsspsupport:i:, authentication level:i:, autoreconnection enabled:i:. Для FreeRDP — еквівалентні прапорці.

Налаштування зберігати в JSON у ~/Library/Application Support/IAPConnect/, паролі — тільки в Keychain (ключ: проєкт + ВМ + користувач).

### 6. UI
- Ліворуч: проєкт, список ВМ зі статусом (кольорова крапка), внизу активний акаунт.
- Праворуч: картка вибраної ВМ (статус, зона), стан тунелю (підключено / підключається / помилка), локальний порт, кількість перепідключень, кнопки дій, вкладка «Налаштування підключення».
- Внизу: лог подій з часом (старт тунелю, помилки gcloud, перепідключення, запуск RDP).

## Етапи
1. MVP: пошук gcloud, акаунт, список ВМ, старт/стоп тунелю, генерація .rdp і запуск Windows App.
2. Налаштування підключення по ВМ + Keychain.
3. Бекенд FreeRDP з автологіном.
4. Автоперепідключення тунелю, лог, кілька тунелів, полірування UI.

Після кожного етапу: коротко опиши, що зроблено і як перевірити на win-server-01.

## Поза обсягом
- Вбудований RDP-рендерер (використовуємо Windows App / FreeRDP).
- Menu bar, SSH, SQL Server, Smart cards, Restricted Admin mode.