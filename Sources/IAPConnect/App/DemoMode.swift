import Foundation

/// Тільки debug-збірка: `IAPCONNECT_DEBUG_GCLOUD=/шлях/до/фейкового/gcloud` підставляє демо-дані
/// (для скріншотів у README й перевірки «Початку роботи»). Справжні налаштування, підключення
/// й Keychain при цьому не читаються й не перезаписуються.
///
/// Додатково в демо-режимі:
/// - `IAPCONNECT_DEBUG_BREW` — шлях до фейкового brew (файлу може не бути: «Homebrew не встановлено»);
/// - `IAPCONNECT_DEBUG_FREERDP` — шлях до FreeRDP (файлу може не бути);
/// - `IAPCONNECT_DEBUG_WINDOWSAPP=0` — вважати, що Windows App не встановлено;
/// - `IAPCONNECT_DEBUG_ONBOARDING=0` — «Початок роботи» вже пройдено.
enum DemoMode {
    #if DEBUG
    private static func value(_ name: String) -> String? { ProcessInfo.processInfo.environment[name] }
    static let gcloudPath = value("IAPCONNECT_DEBUG_GCLOUD")
    static let brewPath = isActive ? value("IAPCONNECT_DEBUG_BREW") : nil
    static let freeRDPPath = isActive ? value("IAPCONNECT_DEBUG_FREERDP") : nil
    static let hidesWindowsApp = isActive && value("IAPCONNECT_DEBUG_WINDOWSAPP") == "0"
    static let onboardingFinished = value("IAPCONNECT_DEBUG_ONBOARDING") == "0"
    #else
    static let gcloudPath: String? = nil
    static let brewPath: String? = nil
    static let freeRDPPath: String? = nil
    static let hidesWindowsApp = false
    static let onboardingFinished = false
    #endif

    static var isActive: Bool { gcloudPath != nil }

    /// На скріншотах — типові шляхи замість реальних шляхів до фейкових скриптів.
    static let shownGCloudPath = "/opt/homebrew/bin/gcloud"
    static let shownFreeRDPPath = "/opt/homebrew/bin/sdl-freerdp"
}
