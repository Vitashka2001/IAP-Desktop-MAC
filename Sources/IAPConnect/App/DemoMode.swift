import Foundation

/// Тільки debug-збірка: `IAPCONNECT_DEBUG_GCLOUD=/шлях/до/фейкового/gcloud` підставляє демо-дані
/// (для скріншотів у README). Справжні налаштування програми при цьому не читаються й не перезаписуються.
enum DemoMode {
    #if DEBUG
    static let gcloudPath = ProcessInfo.processInfo.environment["IAPCONNECT_DEBUG_GCLOUD"]
    #else
    static let gcloudPath: String? = nil
    #endif

    static var isActive: Bool { gcloudPath != nil }

    /// На скріншотах — типовий шлях замість реального шляху до фейкового скрипта.
    static let shownGCloudPath = "/opt/homebrew/bin/gcloud"
}
