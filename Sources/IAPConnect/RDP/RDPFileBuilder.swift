import Foundation

/// Генерує вміст .rdp-файлу для Windows App.
///
/// Пароль у файл НЕ пишеться: на macOS Windows App його ігнорує, а файл лежав би на диску.
enum RDPFileBuilder {
    static func build(host: String, port: UInt16, settings s: ConnectionSettings) -> String {
        var lines: [String] = []
        func str(_ key: String, _ value: String) { lines.append("\(key):s:\(value)") }
        func int(_ key: String, _ value: Int) { lines.append("\(key):i:\(value)") }

        str("full address", "\(host):\(port)")

        if s.automaticLogon, !s.qualifiedUsername.isEmpty {
            str("username", s.qualifiedUsername)
        }

        switch s.displayMode {
        case .fullScreen:
            int("screen mode id", 2)
            int("dynamic resolution", 1)
        case .fitWindow:
            int("screen mode id", 1)
            int("dynamic resolution", 1)
        case .fixed:
            int("screen mode id", 1)
            int("desktopwidth", s.desktopWidth)
            int("desktopheight", s.desktopHeight)
            int("dynamic resolution", 0)
        }
        int("smart sizing", 0)
        int("session bpp", s.colorDepth.rawValue)

        int("displayconnectionbar", 1)
        int("pinconnectionbar", s.connectionBar == .show ? 1 : 0)

        switch s.audioPlayback {
        case .local: int("audiomode", 0)
        case .remote: int("audiomode", 1)
        case .off: int("audiomode", 2)
        }
        int("audiocapturemode", s.redirectMicrophone ? 1 : 0)

        int("redirectclipboard", s.redirectClipboard ? 1 : 0)
        let drive = s.drivePath.trimmingCharacters(in: .whitespaces)
        str("drivestoredirect", s.redirectDrive && !drive.isEmpty ? drive : "")
        int("redirectprinters", s.redirectPrinters ? 1 : 0)

        switch s.windowsShortcuts {
        case .never: int("keyboardhook", 0)
        case .always: int("keyboardhook", 1)
        case .fullScreenOnly: int("keyboardhook", 2)
        }

        int("enablecredsspsupport", s.networkLevelAuthentication ? 1 : 0)
        // Підключення йде на 127.0.0.1, тож ім'я в сертифікаті ВМ ніколи не збігається.
        // Кінцеву точку вже автентифікує IAP (TLS до Google + IAM), тому не показуємо попередження.
        int("authentication level", 0)
        int("autoreconnection enabled", s.autoReconnectTunnel ? 1 : 0)

        return lines.joined(separator: "\r\n") + "\r\n"
    }
}
