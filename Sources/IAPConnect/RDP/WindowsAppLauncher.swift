import AppKit
import Foundation

enum RDPLaunchError: LocalizedError {
    case windowsAppNotInstalled
    case cannotWriteFile(String)

    var errorDescription: String? {
        switch self {
        case .windowsAppNotInstalled:
            return String(localized: "Windows App не встановлено. Встановіть її з App Store (Microsoft Windows App).")
        case .cannotWriteFile(let message):
            return String(localized: "Не вдалося створити .rdp-файл: \(message)")
        }
    }
}

/// Тимчасові .rdp-файли: `$TMPDIR/IAPConnect/<uuid>/<vm>.rdp`, права 0600.
enum TemporaryRDPFile {
    static var rootDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("IAPConnect", isDirectory: true)
    }

    static func write(_ content: String, name: String) throws -> URL {
        let fm = FileManager.default
        let dir = rootDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let safeName = name.replacingOccurrences(of: "/", with: "_")
            let url = dir.appendingPathComponent("\(safeName).rdp")
            try Data(content.utf8).write(to: url, options: [.atomic])
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return url
        } catch {
            throw RDPLaunchError.cannotWriteFile(error.localizedDescription)
        }
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    static func purgeAll() {
        try? FileManager.default.removeItem(at: rootDirectory)
    }
}

/// Бекенд A: Microsoft Windows App (`com.microsoft.rdc.macos`).
@MainActor
enum WindowsAppLauncher {
    nonisolated static let bundleIdentifier = "com.microsoft.rdc.macos"
    /// Скільки чекати перед видаленням .rdp — Windows App читає файл асинхронно після запуску.
    static let fileLifetime: Duration = .seconds(30)

    static var applicationURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    static var isInstalled: Bool { !DemoMode.hidesWindowsApp && applicationURL != nil }

    static func launch(host: String, port: UInt16, settings: ConnectionSettings, connectionName: String) async throws {
        guard let appURL = applicationURL else { throw RDPLaunchError.windowsAppNotInstalled }

        let content = RDPFileBuilder.build(host: host, port: port, settings: settings)
        let fileURL = try TemporaryRDPFile.write(content, name: connectionName)

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: configuration)
        } catch {
            TemporaryRDPFile.remove(fileURL)
            throw error
        }

        Task {
            try? await Task.sleep(for: fileLifetime)
            TemporaryRDPFile.remove(fileURL)
        }
    }

    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    /// Повністю закриває Windows App. Якщо вона не завершилася за `grace`
    /// (наприклад, показала діалог «Вийти?»), завершує примусово.
    /// Повертає `false`, якщо Windows App не була запущена.
    @discardableResult
    static func quit(grace: Duration = .seconds(4)) async -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        guard !apps.isEmpty else { return false }
        for app in apps { app.terminate() }

        let deadline = ContinuousClock.now + grace
        while ContinuousClock.now < deadline {
            if apps.allSatisfy(\.isTerminated) { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        for app in apps where !app.isTerminated { app.forceTerminate() }
        return true
    }
}
