import Foundation

/// Загальні налаштування програми (не прив'язані до ВМ).
struct AppPreferences: Codable, Equatable, Sendable {
    /// Шлях до gcloud, вказаний вручну. `nil` — автопошук.
    var gcloudPath: String?
    var lastProjectID: String?
    /// Шлях до sdl-freerdp / xfreerdp, вказаний вручну. `nil` — автопошук.
    var freeRDPPath: String?

    init(gcloudPath: String? = nil, lastProjectID: String? = nil, freeRDPPath: String? = nil) {
        self.gcloudPath = gcloudPath
        self.lastProjectID = lastProjectID
        self.freeRDPPath = freeRDPPath
    }
}

/// `~/Library/Application Support/IAPConnect/`
enum AppSupport {
    static let folderName = "IAPConnect"

    static func directory(fileManager fm: FileManager = .default) throws -> URL {
        let base = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = base.appendingPathComponent(folderName, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }
}

/// Простий JSON-файл зі значенням типу `T`.
struct JSONFileStore<T: Codable>: Sendable {
    let url: URL

    init(url: URL) {
        self.url = url
    }

    init(fileName: String) throws {
        self.url = try AppSupport.directory().appendingPathComponent(fileName)
    }

    func load() throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(T.self, from: data)
    }

    func save(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try data.write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
