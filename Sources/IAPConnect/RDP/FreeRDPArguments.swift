import Foundation

/// Аргументи командного рядка FreeRDP 3 (sdl-freerdp / xfreerdp).
///
/// Усі аргументи передаються через stdin (`/args-from:stdin`, по одному на рядок),
/// тож пароль не з'являється у списку процесів (`ps`).
enum FreeRDPArguments {
    enum BuildError: LocalizedError, Equatable {
        case lineBreakInValue(String)

        var errorDescription: String? {
            switch self {
            case .lineBreakInValue(let field):
                return String(localized: "Поле «\(field)» містить перенос рядка — FreeRDP не може його прийняти")
            }
        }
    }

    /// Ім'я спільної папки на сервері (видно як диск у «Цей ПК»).
    static let driveShareName = "IAPConnect"

    static func build(
        host: String,
        port: UInt16,
        settings s: ConnectionSettings,
        password: String?,
        title: String,
        sdlClient: Bool = true
    ) throws -> [String] {
        let username = s.username.trimmingCharacters(in: .whitespaces)
        let domain = s.domain.trimmingCharacters(in: .whitespaces)
        let drive = s.drivePath.trimmingCharacters(in: .whitespaces)

        for (field, value) in [(String(localized: "Користувач"), username), (String(localized: "Домен"), domain), (String(localized: "Пароль"), password ?? ""), (String(localized: "Папка"), drive), (String(localized: "Назва"), title)]
        where value.contains(where: \.isNewline) {
            throw BuildError.lineBreakInValue(field)
        }

        var args: [String] = ["/v:\(host):\(port)"]
        if !username.isEmpty {
            args.append("/u:\(username)")
            if !domain.isEmpty, !username.contains("\\"), !username.contains("@") {
                args.append("/d:\(domain)")
            }
        }
        if s.automaticLogon, let password, !password.isEmpty {
            args.append("/p:\(password)")
        }

        args.append("/t:\(title)")
        // RDP-клієнт підключається до 127.0.0.1, тож ім'я в сертифікаті ВМ не збігається ніколи;
        // кінцеву точку вже автентифікує IAP (TLS до Google + IAM).
        args.append("/cert:ignore")

        switch s.displayMode {
        case .fullScreen:
            args += ["/f", "+dynamic-resolution"]
        case .fitWindow:
            args += ["/size:90%", "+dynamic-resolution"]
        case .fixed:
            args.append("/size:\(s.desktopWidth)x\(s.desktopHeight)")
        }
        args.append("/bpp:\(s.colorDepth.rawValue)")

        switch s.connectionBar {
        case .show: args.append("/floatbar:sticky:on,default:visible,show:fullscreen")
        case .autoHide: args.append("/floatbar:sticky:off,default:hidden,show:fullscreen")
        }

        switch s.audioPlayback {
        case .local: args.append("/sound")
        case .remote: args.append("/audio-mode:1")
        case .off: args.append("/audio-mode:2")
        }
        if s.redirectMicrophone { args.append("/microphone") }

        args.append(s.redirectClipboard ? "+clipboard" : "-clipboard")
        if s.redirectDrive, !drive.isEmpty {
            args.append("/drive:\(driveShareName),\(drive)")
        }
        if s.redirectPrinters { args.append("/printer") }

        switch s.windowsShortcuts {
        case .always: args.append("+grab-keyboard")
        case .never: args.append("-grab-keyboard")
        case .fullScreenOnly: break
        }

        if !s.networkLevelAuthentication {
            args.append("/sec:nla:off")
        }
        if s.autoReconnectTunnel {
            args.append("+auto-reconnect")
        }
        if sdlClient {
            // Своє вікно «The connection is being established» SDL малює дуже грубо —
            // хід підключення й помилки показує IAP Connect.
            args.append("-sdl-connection-dialog")
        }
        args.append("/log-level:WARN")
        return args
    }

    /// Вміст stdin для `/args-from:stdin`.
    static func stdinPayload(_ arguments: [String]) -> Data {
        Data((arguments.joined(separator: "\n") + "\n").utf8)
    }

    /// Аргументи для журналу: пароль замінено зірочками.
    static func redacted(_ arguments: [String]) -> [String] {
        arguments.map { $0.hasPrefix("/p:") ? "/p:********" : $0 }
    }
}

/// Пошук бінарника FreeRDP. Перевага — SDL-клієнт (не потребує XQuartz).
enum FreeRDPLocator {
    static let candidatePaths: [String] = [
        "/opt/homebrew/bin/sdl-freerdp3",
        "/opt/homebrew/bin/sdl-freerdp",
        "/usr/local/bin/sdl-freerdp3",
        "/usr/local/bin/sdl-freerdp",
        "/opt/homebrew/bin/xfreerdp3",
        "/opt/homebrew/bin/xfreerdp",
        "/usr/local/bin/xfreerdp3",
        "/usr/local/bin/xfreerdp",
    ]

    static let installHint = "brew install freerdp"

    static func locate(customPath: String?) -> URL? {
        let fm = FileManager.default
        if let demo = DemoMode.freeRDPPath {
            return fm.isExecutableFile(atPath: demo) ? URL(fileURLWithPath: demo) : nil
        }
        if let custom = customPath?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            let expanded = (custom as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: expanded) ? URL(fileURLWithPath: expanded) : nil
        }
        return candidatePaths.first(where: fm.isExecutableFile(atPath:)).map(URL.init(fileURLWithPath:))
    }

    /// xfreerdp на macOS потребує XQuartz.
    static func needsXQuartz(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix("xfreerdp")
    }
}

/// Пояснення помилок FreeRDP за кодами ERRCONNECT_* у stderr.
enum FreeRDPErrorParser {
    private static let known: [(String, String)] = [
        ("ERRCONNECT_LOGON_FAILURE", String(localized: "невірне ім'я користувача або пароль")),
        ("ERRCONNECT_AUTHENTICATION_FAILED", String(localized: "помилка автентифікації (перевірте логін, пароль і домен)")),
        ("ERRCONNECT_WRONG_PASSWORD", String(localized: "невірний пароль")),
        ("ERRCONNECT_PASSWORD_EXPIRED", String(localized: "термін дії пароля минув")),
        ("ERRCONNECT_PASSWORD_MUST_CHANGE", String(localized: "пароль потрібно змінити")),
        ("ERRCONNECT_PASSWORD_CERTAINLY_EXPIRED", String(localized: "термін дії пароля минув")),
        ("ERRCONNECT_ACCOUNT_LOCKED_OUT", String(localized: "обліковий запис заблоковано")),
        ("ERRCONNECT_ACCOUNT_DISABLED", String(localized: "обліковий запис вимкнено")),
        ("ERRCONNECT_ACCOUNT_EXPIRED", String(localized: "термін дії облікового запису минув")),
        ("ERRCONNECT_ACCOUNT_RESTRICTION", String(localized: "обмеження облікового запису")),
        ("ERRCONNECT_LOGON_TYPE_NOT_GRANTED", String(localized: "користувачу заборонено вхід через RDP")),
        ("ERRCONNECT_SECURITY_NEGO_CONNECT_FAILED", String(localized: "не вдалося узгодити безпеку (спробуйте змінити NLA)")),
        ("ERRCONNECT_TLS_CONNECT_FAILED", String(localized: "помилка TLS-з'єднання")),
        ("ERRCONNECT_CONNECT_CANCELLED", String(localized: "підключення скасовано")),
        ("ERRCONNECT_CONNECT_FAILED", String(localized: "не вдалося з'єднатися — перевірте тунель")),
        ("ERRCONNECT_CONNECT_TRANSPORT_FAILED", String(localized: "розірвано транспортне з'єднання — перевірте тунель")),
        ("ERRCONNECT_DNS_NAME_NOT_FOUND", String(localized: "адресу не знайдено")),
    ]

    private static let authenticationCodes = [
        "ERRCONNECT_LOGON_FAILURE",
        "ERRCONNECT_AUTHENTICATION_FAILED",
        "ERRCONNECT_WRONG_PASSWORD",
    ]

    /// Сервер відхилив облікові дані — є сенс запитати їх ще раз.
    static func isAuthenticationFailure(_ stderr: String) -> Bool {
        authenticationCodes.contains { stderr.contains($0) }
    }

    /// `nil` — сесія завершилася штатно.
    static func describe(exitCode: Int32, stderr: String) -> String? {
        for (code, text) in known where stderr.contains(code) {
            if code == "ERRCONNECT_CONNECT_CANCELLED" { return nil }
            return "\(text) (\(code))"
        }
        // 0 — успіх, 1 — розрив, 2 — вихід із системи, 11 — відключено користувачем.
        if [0, 1, 2, 11].contains(exitCode) { return nil }
        let lastError = stderr
            .split(whereSeparator: \.isNewline)
            .last { $0.contains("[ERROR]") }
            .map { line -> String in
                // `[час] [pid:tid] [ERROR][модуль] - [функція]: текст` → `текст`
                if let range = line.range(of: "]: ", options: .backwards) {
                    return String(line[range.upperBound...])
                }
                return String(line)
            }
        return lastError.map { String(localized: "\($0) (код \(exitCode))") } ?? String(localized: "FreeRDP завершився з кодом \(exitCode)")
    }
}
