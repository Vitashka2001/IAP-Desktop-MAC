<p align="center">
  <img src="docs/images/icon.png" width="96" height="96" alt="">
</p>

<h1 align="center">IAP Connect</h1>

<p align="center">
  A native macOS app for RDP to Windows VMs in Google Cloud through Identity-Aware Proxy.
  <br>
  <a href="README.md">Українська</a> · <b>English</b>
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="No dependencies" src="https://img.shields.io/badge/dependencies-0-brightgreen">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-blue"></a>
</p>

<p align="center">
  <img src="docs/images/main_en.png" width="820" alt="IAP Connect main window">
</p>

IAP Connect runs `gcloud compute start-iap-tunnel` as a child process, picks a free local port and opens
an RDP client (FreeRDP or Microsoft Windows App) on `127.0.0.1:<port>`. The VM needs no external IP
address and RDP is never exposed to the internet: access is controlled by IAM and IAP.

## Contents

- [Features](#features)
- [Get started](#get-started)
- [What a GCP administrator must set up](#what-a-gcp-administrator-must-set-up)
- [How often you need to sign in to Google again](#how-often-you-need-to-sign-in-to-google-again)
- [Usage](#usage)
- [Security](#security)
- [Troubleshooting](#troubleshooting)
- [Development](#development)
- [License](#license)

## Features

- **Get Started** on first launch: installs gcloud and FreeRDP **with one button** (and Homebrew if needed), guides you
  through Google sign-in and project choice, and saves your Windows sign-in. Completed steps are checked off automatically.
- Finds `gcloud` automatically (`/opt/homebrew/bin`, `/usr/local/bin`, `~/google-cloud-sdk/bin`) or uses a custom path.
- Sign in with `gcloud auth login`, switch accounts, and get **warned when the sign-in expires**
  (a “Sign In Again” banner and a bouncing Dock icon).
- Pick a project from the list or by ID; VM list with status, zone, OS and search (⌘F).
- IAP tunnel on `127.0.0.1` only, free port from 13389, **automatic reconnect** (1, 2, 5, 10 s…, up to 30
  attempts in a row), several tunnels to different VMs at once, a counter on the Dock icon.
- Two RDP clients:
  - **FreeRDP** (`sdl-freerdp`, recommended) — with real automatic sign-in: the password from Keychain is passed via
    stdin and never shows up in `ps`. If there is no password or the server rejects it, IAP Connect shows its own sign-in sheet;
  - **Windows App** from Microsoft — through a temporary `.rdp` file (no password, deleted after 30 s).
- Per-VM settings: credentials, resolution, color depth, sound, microphone, clipboard, folder, printers, NLA and more.
  Passwords are stored in the macOS Keychain only.
- **Open RDP** ⇄ **Close RDP** closes both the tunnel and the client. Close the RDP window yourself and the tunnel closes too.
- Event log with filters, copy and save to file; also written to `~/Library/Logs/IAPConnect/`.
- Ukrainian and English (follows the system language or the choice in Settings).
- No third-party dependencies, only system frameworks. Builds without Xcode.

## Get started

You need a Mac with macOS 14 or later and a Google account that has been
[given access to the project](#what-a-gcp-administrator-must-set-up). The app helps you install everything else.

### 1. Install IAP Connect

1. Download `IAP-Connect-<version>.dmg` from
   [**Releases**](https://github.com/Vitashka2001/IAP-Desktop-MAC/releases/latest).
2. Open the `.dmg` and drag **IAP Connect** onto the **Applications** shortcut.
3. **Allow the first launch.** The app is not signed with an Apple Developer certificate and not notarized,
   so macOS first blocks it, saying it cannot verify the developer. This is expected:

   | macOS | What to do |
   |---|---|
   | 15 Sequoia and later | Open the app → click **Done** in the warning → **System Settings → Privacy & Security** → at the bottom, next to “IAP Connect was blocked…”, click **Open Anyway** → confirm with your password or Touch ID → **Open Anyway** again. |
   | 14 Sonoma | Right-click (Control-click) the app in Applications → **Open** → **Open**. |
   | any, via Terminal | `xattr -dr com.apple.quarantine "/Applications/IAP Connect.app"` |

   The approval is needed once after each install or update.

<details>
<summary>Why these approvals, and is it safe</summary>

macOS (Gatekeeper) opens without questions only apps signed with an Apple Developer certificate and checked
by Apple (notarization, $99 a year). IAP Connect is distributed without them, so after a download from the
internet macOS puts a quarantine flag on it and asks for explicit approval. You can verify the app: the code
is open, and the `.dmg` is built with `make dmg` from this repository.
</details>

### 2. Install the rest with one button

The first launch opens the **Get Started** screen. Click **Install Everything Needed**:

<p align="center">
  <img src="docs/images/start_en.png" width="760" alt="Get Started: the Install Everything Needed button">
</p>

- **Google Cloud CLI** — Google's official tool: sign-in, VM list, tunnels.
- **FreeRDP** — the recommended RDP client: it signs in to Windows with your saved password.
- **Windows App** from Microsoft — an optional alternative from the App Store; you type the password in it yourself.

Progress is shown right there, and you can cancel it. If something goes wrong, the app explains why
and offers to try again.

<p align="center">
  <img src="docs/images/install_en.png" width="760" alt="Installation progress">
</p>

> **No [Homebrew](https://brew.sh)?** The software is installed through it. On Apple Silicon, IAP Connect downloads
> the official `Homebrew.pkg`, checks its signature and opens the installer; on Intel, it opens the official script
> in Terminal. Complete the installer (it needs the Mac administrator password) and the rest continues automatically.

### 3. Sign in to Google and choose a project

1. Click **Sign In with Browser** and use the account that has access to the project with your VMs.
2. Choose the project from the list or type its ID as shown in the Google Cloud Console.

### 4. Save your Windows sign-in

Pick a VM, enter the Windows user name and password, and click **Save and Open RDP**. The password is stored only
in this Mac's Keychain, and FreeRDP signs in by itself from then on.

<p align="center">
  <img src="docs/images/login_en.png" width="760" alt="Saving the Windows sign-in">
</p>

- Don't know the password? Open the VM in the Google Cloud Console and click **Set Windows password**.
- You can skip this step (**Go to VMs**); IAP Connect will then ask for the password when you connect.
- When macOS first asks for Keychain access, enter your **Mac password** and click **Always Allow**.
  The prompt appears once more after every app update.

### 5. Connect

From now on, select a VM on the left and click **Open RDP** (⌘↩). The **Get Started** button at the bottom of the
sidebar brings the steps back. Next to it is the app version: click it to see what changed.

**Updating:** download the new `.dmg` and replace the app in Applications.

### Other ways to install

<details>
<summary>Install gcloud and FreeRDP manually</summary>

```bash
brew install --cask gcloud-cli
brew install freerdp
```

gcloud without Homebrew:

```bash
curl -fsSLO https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-darwin-arm.tar.gz
tar -xzf google-cloud-cli-darwin-arm.tar.gz -C ~
~/google-cloud-sdk/install.sh --install-python true --usage-reporting false --path-update true
```

`--install-python true` installs a compatible Python (gcloud needs 3.10+; the system Python 3.9 will not work).
On an Intel Mac, replace `darwin-arm` with `darwin-x86_64`.
</details>

<details>
<summary>Build IAP Connect from source</summary>

You need the Command Line Tools with Swift 6 (`xcode-select --install`); Xcode is **not** required.

```bash
git clone https://github.com/Vitashka2001/IAP-Desktop-MAC.git
cd IAP-Desktop-MAC
make signing   # once: a local certificate so macOS remembers Keychain access (optional)
make install   # builds the release version and copies it to /Applications
open /Applications/"IAP Connect.app"
```

The app is built on your Mac, so Gatekeeper does not block it (it was not downloaded from the internet).
See [Development](#code-signing-and-keychain-access) for what `make signing` does.
`make dmg` builds `build/IAP-Connect-<version>.dmg` for colleagues.
</details>

## What a GCP administrator must set up

Once per project (or ask your administrator):

```bash
PROJECT=my-project-123456
USER_EMAIL=you@example.com

# IAP tunnel access and permission to list VMs
gcloud projects add-iam-policy-binding "$PROJECT" \
  --member="user:$USER_EMAIL" --role="roles/iap.tunnelResourceAccessor"
gcloud projects add-iam-policy-binding "$PROJECT" \
  --member="user:$USER_EMAIL" --role="roles/compute.viewer"

# Allow RDP only from the IAP address range
gcloud compute firewall-rules create allow-rdp-from-iap --project="$PROJECT" \
  --network=default --direction=INGRESS --action=allow \
  --rules=tcp:3389 --source-ranges=35.235.240.0/20
```

The tunnel role can also be granted on a single VM instead of the whole project. More:
[IAP TCP forwarding](https://cloud.google.com/iap/docs/using-tcp-forwarding).

## How often you need to sign in to Google again

- The **access token** lives for an hour, but gcloud refreshes it on its own — nothing to do.
- The **sign-in itself** (`gcloud auth login`) usually lasts for months. It ends earlier if:
  - a Google Workspace / Cloud Identity administrator enabled
    [Google Cloud session control](https://support.google.com/a/answer/9368756) — then it lasts the configured
    time (1 to 24 hours);
  - the password was changed, access was revoked, or the account was not used for about 6 months.

What IAP Connect does:

- every 10 minutes and whenever you return to the window, it quietly checks the sign-in
  (`gcloud auth print-access-token --format=none` — the token is never printed);
- it also recognizes an expired sign-in in any gcloud error and in tunnel output;
- as soon as the sign-in expires, an **orange “Sign in to Google again” banner** appears with a “Sign In Again”
  button, plus the same button in the account footer, a log entry and a bouncing Dock icon.

<p align="center">
  <img src="docs/images/reauth_en.png" width="720" alt="Sign-in expired banner">
</p>

RDP sessions that are already open may keep working until the connection drops, but new tunnels will not open until you sign in again.

## Usage

- **Open RDP** (⌘↩) — opens the tunnel and starts the client chosen for the VM.
- **Tunnel Only** (⌥⌘↩) — a tunnel without a client; **Copy Address** gives `127.0.0.1:<port>` for another client.
- **Close RDP** (⇧⌘W) — closes the client (the FreeRDP window, or all of Windows App if it has no other sessions of ours)
  and the tunnel. **Close Tunnel** stops only the gcloud process.
- The **Connection Settings** tab holds the settings of the selected VM; **Save** (⌘S).
  An empty password field means “keep the saved one”.
- ⌘F — search VMs, ⌘R — refresh, ⌃⌘S — sidebar, ⌘, — settings (paths, language).

## Security

- Passwords are stored **only** in the macOS Keychain (service `io.github.vitashka2001.iapconnect.rdp`,
  account `project/VM/user`) and are never written to files, the log or `.rdp` files.
- FreeRDP gets all its arguments via stdin (`/args-from:stdin`): the process list shows only
  `sdl-freerdp /args-from:stdin`.
- Temporary `.rdp` files live in `$TMPDIR/IAPConnect/<uuid>/` with 0700/0600 permissions and no password;
  they are deleted after 30 s, on quit and on the next launch.
- Settings: `~/Library/Application Support/IAPConnect/` (`preferences.json`, `connections.json`, mode 0600).
- The tunnel listens on `127.0.0.1` only. The sign-in check never brings the token into the app at all.
- `authentication level:i:0` in `.rdp`: the client connects to `127.0.0.1`, so the name in the VM certificate
  would never match. The endpoint is authenticated by IAP (TLS to Google + IAM).

To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| “gcloud does not start: Python 3.10+ is required” | Run `~/google-cloud-sdk/install.sh --install-python true` or install via Homebrew. |
| Tunnel: `4033: not authorized` | The `roles/iap.tunnelResourceAccessor` role is missing. |
| Tunnel: `4003: failed to connect to backend` | The VM is stopped or the firewall does not allow `35.235.240.0/20` on 3389. |
| VM list: `Required 'compute.instances.list' permission` | The `roles/compute.viewer` role is missing or the project ID is wrong. |
| “Cannot verify the developer” / “IAP Connect was blocked” | The `.dmg` app is not notarized — see [Install IAP Connect](#1-install-iap-connect), item 3. |
| macOS asks for Keychain access after an update | The signature changed — click **Always Allow** once. |
| The “Install” button ends with an error | **Copy Output** gives you the full brew output; the same commands are under “Install manually”. |
| Windows App asks for the password | macOS does not allow passing the password via `.rdp`. Choose FreeRDP for automatic sign-in. |

Detailed log: the **Everything (with gcloud output)** filter in the event log, or
`IAPCONNECT_LOG_STDERR=1 /Applications/"IAP Connect.app"/Contents/MacOS/IAPConnect`.

## Development

```bash
make test          # tests (Swift Testing)
make test-freerdp  # check arguments against a real sdl-freerdp (~20 s)
make app           # build/IAP Connect.app (release)
make run           # debug build + launch
make install       # copy the .app to /Applications (INSTALL_DIR=… for another folder)
make dmg           # build/IAP-Connect-<version>.dmg: Apple Silicon + Intel, instructions inside
```

### Layout

```
Sources/IAPConnect/
├── App/        entry point, AppDelegate (tunnel shutdown), AppState, language, demo mode
├── Setup/      gcloud and FreeRDP installation through Homebrew, the Homebrew installer
├── GCloud/     gcloud discovery, process runner, JSON models, error parsing
├── Tunnel/     IAPTunnel (process + state), TunnelManager, PortAllocator, stderr parsing
├── RDP/        .rdp generation and Windows App launch; FreeRDP arguments, discovery and sessions
├── Settings/   ConnectionSettings (per VM), AppPreferences, JSON storage, Keychain
├── Logging/    event log
└── UI/         SwiftUI views (including Get Started)
Tests/IAPConnectTests/   unit tests + tunnel integration tests with a fake gcloud
Resources/en.lproj/      English localization
scripts/                 .app build, local certificate, icon generation
```

### Code signing and Keychain access

macOS ties permission to read a Keychain password to the app's signature. An ad-hoc signature changes
with every build. `make signing` (`scripts/setup-signing.sh`) creates a self-signed certificate
“IAP Connect Local Signing” in a separate keychain once; after that `make app` signs the app with it.
For non-Apple certificates macOS still ties access to the code hash, so there is **one** Keychain prompt
after each update. Status: `scripts/setup-signing.sh --status`, removal: `--remove`.

### Without Xcode

In the macOS 27 SDK, `@State` is a macro whose plugin is missing from the Command Line Tools, so view
state is declared explicitly:

```swift
private let draftState = State(initialValue: "")
private var draft: String {
    get { draftState.wrappedValue }
    nonmutating set { draftState.wrappedValue = newValue }
}
// binding: draftState.projectedValue
```

For the same reason there is no `#Preview`. `Package.swift` explicitly loads the `TestingMacros` plugin
when Swift Build does not pass it.

### Localization

Strings in the code are Ukrainian inside `String(localized: "…")`; the Ukrainian text is the key. Translations
live in `Resources/en.lproj/Localizable.strings`. Interpolations: `String` → `%@`, `Int` → `%lld`,
`Int32` → `%d`. Pass ports as `String(port)`, otherwise they get a thousands separator (“13 389”). `LocalizationTests` checks that every translation exists and the specifiers match.
To try English: `"build/IAP Connect.app/Contents/MacOS/IAPConnect" -AppleLanguages "(en)"`.

### Debug build

| Environment variable | Effect |
|---|---|
| `IAPCONNECT_DEBUG_GCLOUD=/path/to/gcloud` | demo mode: a different gcloud; real settings and Keychain untouched (other variables in `DemoMode.swift`) |
| `IAPCONNECT_DEBUG_APPEARANCE=dark` | dark appearance |
| `IAPCONNECT_DEBUG_FORCE_HOVER=1` | show all hover effects |
| `IAPCONNECT_DEBUG_HOOKS=1` | control via distributed notifications (see `IAPConnectApp.swift`) |

The screenshots in this README were taken in demo mode with made-up data.

Changelog — [CHANGELOG.md](CHANGELOG.md), original specification (in Ukrainian) — [SPEC.md](SPEC.md).

## License

[MIT](LICENSE) © 2026 Vitashka2001.

IAP Connect is an independent project and is not affiliated with Google or Microsoft. Google Cloud,
Identity-Aware Proxy and Windows are trademarks of their respective owners.
