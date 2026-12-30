import Darwin
import Foundation

/// Те, що «Початок роботи» вміє встановити сам через Homebrew.
enum SetupComponent: String, CaseIterable, Identifiable, Sendable {
    case gcloud, freeRDP

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gcloud: return "Google Cloud CLI"
        case .freeRDP: return "FreeRDP"
        }
    }

    var brewArguments: [String] {
        switch self {
        case .gcloud: return ["install", "--cask", "gcloud-cli"]
        case .freeRDP: return ["install", "freerdp"]
        }
    }

    /// Та сама команда для Термінала.
    var command: String { "brew " + brewArguments.joined(separator: " ") }
}

/// Homebrew: пошук, оточення для запуску без запитань, офіційний інсталятор.
enum Homebrew {
    static let candidatePaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]

    /// Офіційний підписаний і нотаризований пакет (тільки Apple Silicon).
    static let packageURL = URL(string: "https://github.com/Homebrew/brew/releases/latest/download/Homebrew.pkg")!
    /// Apple Developer Team ID, яким підписано Homebrew.pkg.
    static let packageTeamID = "927JGANW46"
    static let packageReceipt = "sh.brew.homebrew"
    /// Офіційна команда з https://brew.sh — для Intel, де пакета немає.
    static let installCommand = #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#

    static func locate(candidates: [String] = candidatePaths) -> URL? {
        if let demo = DemoMode.brewPath {
            return FileManager.default.isExecutableFile(atPath: demo) ? URL(fileURLWithPath: demo) : nil
        }
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:)).map(URL.init(fileURLWithPath:))
    }

    /// Оточення, у якому brew нічого не питає: stdin закритий, тож будь-яке запитання зірвало б установку.
    static func environment(base: [String: String] = ProcessEnvironment.standard()) -> [String: String] {
        var env = base
        env["NONINTERACTIVE"] = "1"
        // Homebrew 6+ типово питає підтвердження перед установкою.
        env["HOMEBREW_NO_ASK"] = "1"
        env["HOMEBREW_NO_COLOR"] = "1"
        env["HOMEBREW_NO_EMOJI"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_ANALYTICS"] = "1"
        // Не прибирати чужі старі версії — ми лише ставимо своє.
        env["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
        return env
    }

    /// Вивід `pkgutil --check-signature`: перший сертифікат — Developer ID Installer саме Homebrew.
    static func isTrustedSignature(exitCode: Int32, output: String) -> Bool {
        guard exitCode == 0 else { return false }
        return output.split(whereSeparator: \.isNewline).contains { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            return text.hasPrefix("1. Developer ID Installer:") && text.hasSuffix("(\(packageTeamID))")
        }
    }

    /// Коротка причина збою з виводу brew.
    static func failureMessage(output: [String], exitCode: Int32) -> String {
        let text = output.joined(separator: "\n")
        if text.contains("Could not resolve host") || text.contains("Failed to connect to") || text.contains("Network is unreachable") {
            return String(localized: "Немає з'єднання з інтернетом або сервером Homebrew. Перевірте мережу (VPN, проксі) і спробуйте ще раз.")
        }
        if text.contains("process has already locked") || text.contains("Another `brew") || text.contains("Another active Homebrew") {
            return String(localized: "Homebrew зайнятий: інша команда brew ще працює. Дочекайтеся її завершення і спробуйте ще раз.")
        }
        if text.contains("not writable") {
            return String(localized: "Немає прав на теку Homebrew — імовірно, його встановив інший користувач цього Mac. Попросіть цього користувача виконати команду в Терміналі.")
        }
        let lines = output.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let error = lines.last(where: { $0.hasPrefix("Error:") }) {
            return String(error.dropFirst("Error:".count)).trimmingCharacters(in: .whitespaces)
        }
        return lines.last ?? String(localized: "brew завершився з кодом \(exitCode)")
    }
}

/// Відомості про цей Mac, від яких залежить спосіб установки Homebrew.
enum HostInfo {
    /// Справжній процесор, навіть якщо програма працює через Rosetta.
    static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    /// Чи входить користувач до групи admin (gid 80): без цього Homebrew не встановити.
    static var isAdministrator: Bool {
        let count = getgroups(0, nil)
        guard count > 0 else { return false }
        var groups = [gid_t](repeating: 0, count: Int(count))
        return getgroups(count, &groups) > 0 && groups.contains(80)
    }
}
