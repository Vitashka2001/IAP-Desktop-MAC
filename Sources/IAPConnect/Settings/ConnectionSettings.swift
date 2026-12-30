import Foundation

/// Налаштування RDP-підключення для однієї ВМ.
///
/// Пароль тут НЕ зберігається — тільки в Keychain.
/// Декодування толерантне: відсутні або невідомі значення замінюються типовими,
/// щоб старі JSON-файли не ламалися при додаванні нових полів.
struct ConnectionSettings: Codable, Equatable, Sendable {
    enum DisplayMode: String, Codable, CaseIterable, Sendable {
        case fullScreen, fitWindow, fixed
    }

    enum ColorDepth: Int, Codable, CaseIterable, Sendable {
        case bits16 = 16, bits24 = 24, bits32 = 32
    }

    enum ConnectionBar: String, Codable, CaseIterable, Sendable {
        case show, autoHide
    }

    enum AudioPlayback: String, Codable, CaseIterable, Sendable {
        case local, remote, off
    }

    enum WindowsShortcuts: String, Codable, CaseIterable, Sendable {
        case fullScreenOnly, always, never
    }

    enum Backend: String, Codable, CaseIterable, Sendable {
        case windowsApp, freeRDP

        /// Клієнт для ВМ без збережених налаштувань. FreeRDP зручніший (входить сам),
        /// Windows App — лише коли встановлено тільки її.
        static func preferred(freeRDPInstalled: Bool, windowsAppInstalled: Bool) -> Backend {
            !freeRDPInstalled && windowsAppInstalled ? .windowsApp : .freeRDP
        }
    }

    // Облікові дані
    var username = ""
    var domain = ""
    var automaticLogon = true

    // Підключення
    var connectionTimeout = 30
    var serverPort = 3389
    var backend: Backend = .windowsApp
    var autoReconnectTunnel = true
    var networkLevelAuthentication = true

    // Екран
    var displayMode: DisplayMode = .fullScreen
    var desktopWidth = 1920
    var desktopHeight = 1080
    var colorDepth: ColorDepth = .bits32
    var connectionBar: ConnectionBar = .show

    // Ресурси
    var audioPlayback: AudioPlayback = .local
    var redirectMicrophone = false
    var redirectClipboard = true
    var redirectDrive = false
    var drivePath = ""
    var redirectPrinters = false
    var windowsShortcuts: WindowsShortcuts = .fullScreenOnly

    init() {}

    /// `DOMAIN\user`, якщо домен задано і користувач ще не містить домен / UPN.
    var qualifiedUsername: String {
        let user = username.trimmingCharacters(in: .whitespaces)
        let dom = domain.trimmingCharacters(in: .whitespaces)
        if dom.isEmpty || user.contains("\\") || user.contains("@") { return user }
        return "\(dom)\\\(user)"
    }

    static let timeoutRange = 5...300
    static let portRange = 1...65535
    static let widthRange = 640...7680
    static let heightRange = 480...4320

    /// Порожній масив — налаштування коректні.
    var validationErrors: [String] {
        var errors: [String] = []
        if !Self.timeoutRange.contains(connectionTimeout) {
            errors.append(String(localized: "таймаут має бути \(Self.timeoutRange.lowerBound)–\(Self.timeoutRange.upperBound) с"))
        }
        if !Self.portRange.contains(serverPort) {
            errors.append(String(localized: "порт сервера має бути 1–65535"))
        }
        if displayMode == .fixed, !Self.widthRange.contains(desktopWidth) || !Self.heightRange.contains(desktopHeight) {
            errors.append(String(localized: "роздільність має бути від 640×480 до 7680×4320"))
        }
        if redirectDrive, drivePath.trimmingCharacters(in: .whitespaces).isEmpty {
            errors.append(String(localized: "оберіть папку для передачі"))
        }
        if username.contains(where: \.isNewline) || domain.contains(where: \.isNewline) {
            errors.append(String(localized: "ім'я користувача і домен не можуть містити переносів рядка"))
        }
        return errors
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case username, domain, automaticLogon
        case connectionTimeout, serverPort, backend, autoReconnectTunnel, networkLevelAuthentication
        case displayMode, desktopWidth, desktopHeight, colorDepth, connectionBar
        case audioPlayback, redirectMicrophone, redirectClipboard, redirectDrive, drivePath, redirectPrinters, windowsShortcuts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ConnectionSettings()

        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }

        username = value(.username, d.username)
        domain = value(.domain, d.domain)
        automaticLogon = value(.automaticLogon, d.automaticLogon)
        connectionTimeout = value(.connectionTimeout, d.connectionTimeout)
        serverPort = value(.serverPort, d.serverPort)
        backend = value(.backend, d.backend)
        autoReconnectTunnel = value(.autoReconnectTunnel, d.autoReconnectTunnel)
        networkLevelAuthentication = value(.networkLevelAuthentication, d.networkLevelAuthentication)
        displayMode = value(.displayMode, d.displayMode)
        desktopWidth = value(.desktopWidth, d.desktopWidth)
        desktopHeight = value(.desktopHeight, d.desktopHeight)
        colorDepth = value(.colorDepth, d.colorDepth)
        connectionBar = value(.connectionBar, d.connectionBar)
        audioPlayback = value(.audioPlayback, d.audioPlayback)
        redirectMicrophone = value(.redirectMicrophone, d.redirectMicrophone)
        redirectClipboard = value(.redirectClipboard, d.redirectClipboard)
        redirectDrive = value(.redirectDrive, d.redirectDrive)
        drivePath = value(.drivePath, d.drivePath)
        redirectPrinters = value(.redirectPrinters, d.redirectPrinters)
        windowsShortcuts = value(.windowsShortcuts, d.windowsShortcuts)
    }
}
