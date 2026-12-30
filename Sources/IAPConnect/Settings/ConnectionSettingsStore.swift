import Foundation
import Observation

/// Налаштування підключення для всіх ВМ: `~/Library/Application Support/IAPConnect/connections.json`.
@MainActor
@Observable
final class ConnectionSettingsStore {
    struct FileContents: Codable, Equatable {
        var version = 1
        /// Ключ — `проєкт/ВМ`.
        var instances: [String: ConnectionSettings] = [:]
    }

    private(set) var contents = FileContents()

    @ObservationIgnored private let file: JSONFileStore<FileContents>?

    /// Читає налаштування з файлу (кидає помилку, якщо файл пошкоджено).
    init(file: JSONFileStore<FileContents>) throws {
        self.file = file
        if let loaded = try file.load() {
            contents = loaded
        }
    }

    /// Тільки в пам'яті: для тестів або коли файл недоступний.
    init() {
        self.file = nil
    }

    static func key(project: String, instance: String) -> String {
        "\(project)/\(instance)"
    }

    func settings(
        project: String,
        instance: String,
        default fallback: ConnectionSettings = ConnectionSettings()
    ) -> ConnectionSettings {
        contents.instances[Self.key(project: project, instance: instance)] ?? fallback
    }

    func hasCustomSettings(project: String, instance: String) -> Bool {
        contents.instances[Self.key(project: project, instance: instance)] != nil
    }

    func save(_ settings: ConnectionSettings, project: String, instance: String) throws {
        var updated = contents
        updated.instances[Self.key(project: project, instance: instance)] = settings
        try file?.save(updated)
        contents = updated
    }

    func remove(project: String, instance: String) throws {
        var updated = contents
        updated.instances.removeValue(forKey: Self.key(project: project, instance: instance))
        try file?.save(updated)
        contents = updated
    }
}
