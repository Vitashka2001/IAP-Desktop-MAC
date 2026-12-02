import AppKit

/// Мова інтерфейсу. macOS обирає локалізацію за `AppleLanguages` у домені програми,
/// тож зміна діє після перезапуску.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, ukrainian = "uk", english = "en"

    var id: String { rawValue }

    /// Назви мов — завжди своєю мовою, щоб їх можна було знайти незалежно від поточної.
    var title: String {
        switch self {
        case .system: String(localized: "Як у системі")
        case .ukrainian: "Українська"
        case .english: "English"
        }
    }

    private static let defaultsKey = "AppleLanguages"

    private static var domainName: String {
        Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
    }

    /// Обрана мова — лише з домену програми (`UserDefaults.standard` повертає ще й системний список).
    static var current: AppLanguage {
        let languages = UserDefaults.standard.persistentDomain(forName: domainName)?[defaultsKey] as? [String]
        guard let first = languages?.first else { return .system }
        return first.hasPrefix("en") ? .english : first.hasPrefix("uk") ? .ukrainian : .system
    }

    static func select(_ language: AppLanguage) {
        if language == .system {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        } else {
            UserDefaults.standard.set([language.rawValue], forKey: defaultsKey)
        }
    }

    /// Яку локалізацію фактично обере macOS для цього варіанта.
    var effective: AppLanguage {
        guard self == .system else { return self }
        let systemLanguages = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[Self.defaultsKey] as? [String]
        let match = Bundle.preferredLocalizations(from: ["uk", "en"], forPreferences: systemLanguages).first
        return match == "en" ? .english : .ukrainian
    }

    /// Мова, якою зараз показано інтерфейс (визначена при запуску).
    static var active: AppLanguage {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true ? .english : .ukrainian
    }

    /// Перезапуск можливий лише з .app-бандла (не з `swift run`).
    static var canRelaunch: Bool { Bundle.main.bundleIdentifier != nil }

    /// Закриває програму (зі звичайним запитом про активні тунелі) і запускає її знову.
    /// Новий екземпляр стартує тільки якщо вихід справді відбувся.
    @MainActor
    static func relaunch() {
        AppDelegate.relaunchAfterQuit = true
        NSApp.terminate(nil)
    }

    /// Викликається з `applicationWillTerminate`: чекає завершення поточного процесу й відкриває бандл.
    static func spawnRelauncher() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$1\"",
            String(ProcessInfo.processInfo.processIdentifier),
            Bundle.main.bundlePath,
        ]
        try? process.run()
    }
}
