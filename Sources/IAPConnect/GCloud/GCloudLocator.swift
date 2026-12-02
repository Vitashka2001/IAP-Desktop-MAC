import Foundation

/// Пошук виконуваного файлу gcloud.
///
/// GUI-програми не успадковують PATH з шелу, тому перевіряємо відомі місця встановлення,
/// а користувач може вказати шлях вручну в налаштуваннях.
enum GCloudLocator {
    static func candidatePaths(home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [String] {
        [
            "/opt/homebrew/bin/gcloud",
            "/usr/local/bin/gcloud",
            "\(home)/google-cloud-sdk/bin/gcloud",
            "/opt/homebrew/share/google-cloud-sdk/bin/gcloud",
            "/usr/local/share/google-cloud-sdk/bin/gcloud",
            "/opt/homebrew/Caskroom/gcloud-cli/latest/google-cloud-sdk/bin/gcloud",
            "/opt/homebrew/Caskroom/google-cloud-sdk/latest/google-cloud-sdk/bin/gcloud",
        ]
    }

    enum Result: Equatable {
        case found(URL)
        /// Користувач вказав шлях, але за ним немає виконуваного gcloud.
        case invalidCustomPath(String)
        case notFound
    }

    static func locate(customPath: String?, home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> Result {
        let fm = FileManager.default

        if let custom = customPath?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            let expanded = (custom as NSString).expandingTildeInPath
            if let url = resolve(expanded, fileManager: fm) {
                return .found(url)
            }
            return .invalidCustomPath(expanded)
        }

        for path in candidatePaths(home: home) where isExecutableFile(path, fileManager: fm) {
            return .found(URL(fileURLWithPath: path))
        }
        return .notFound
    }

    /// Приймає як сам бінарник, так і каталог SDK (`google-cloud-sdk` або його `bin`).
    private static func resolve(_ path: String, fileManager fm: FileManager) -> URL? {
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }

        if isDirectory.boolValue {
            for suffix in ["bin/gcloud", "gcloud"] {
                let candidate = (path as NSString).appendingPathComponent(suffix)
                if isExecutableFile(candidate, fileManager: fm) {
                    return URL(fileURLWithPath: candidate)
                }
            }
            return nil
        }
        return isExecutableFile(path, fileManager: fm) ? URL(fileURLWithPath: path) : nil
    }

    private static func isExecutableFile(_ path: String, fileManager fm: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        return fm.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
            && fm.isExecutableFile(atPath: path)
    }
}
