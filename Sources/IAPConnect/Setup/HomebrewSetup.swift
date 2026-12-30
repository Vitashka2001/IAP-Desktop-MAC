import AppKit
import Foundation

/// Установлення самого Homebrew. Потрібен пароль адміністратора, тож його питає macOS
/// (Installer.app) або Термінал — IAP Connect пароля не бачить.
@MainActor
struct HomebrewSetup {
    enum Method: Equatable, Sendable {
        /// Офіційний Homebrew.pkg в Installer.app.
        case package
        /// Офіційний скрипт у Терміналі (Intel).
        case terminal
    }

    enum SetupError: LocalizedError, Equatable {
        case notAdministrator
        case downloadFailed(String)
        case untrustedPackage
        case cannotOpen
        case timedOut

        var errorDescription: String? {
            switch self {
            case .notAdministrator:
                return String(localized: "Потрібен Homebrew, а встановити його може лише адміністратор цього Mac. Попросіть адміністратора встановити Homebrew (brew.sh) і натисніть «Спробувати ще раз».")
            case .downloadFailed(let reason):
                return String(localized: "Не вдалося завантажити Homebrew: \(reason)")
            case .untrustedPackage:
                return String(localized: "Завантажений пакет Homebrew не має очікуваного підпису, тому IAP Connect його не відкрив. Встановіть Homebrew за інструкцією на brew.sh.")
            case .cannotOpen:
                return String(localized: "Не вдалося відкрити інсталятор Homebrew.")
            case .timedOut:
                return String(localized: "Homebrew так і не з'явився. Завершіть його встановлення і натисніть «Спробувати ще раз».")
            }
        }
    }

    static var method: Method { HostInfo.isAppleSilicon ? .package : .terminal }

    /// Завантажує, перевіряє підпис. Повертає файл, який треба відкрити користувачеві.
    static func prepare(_ method: Method, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("IAPConnect-setup", isDirectory: true)
        // Лишки від запуску, який завершили посеред встановлення.
        try? FileManager.default.removeItem(at: root)
        let folder = root
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        switch method {
        case .package:
            let package = folder.appendingPathComponent("Homebrew.pkg")
            do {
                try await FileDownloader.download(Homebrew.packageURL, to: package, progress: progress)
                try Task.checkCancellation()
                let check = try await ProcessRunner.run(
                    executable: URL(fileURLWithPath: "/usr/sbin/pkgutil"),
                    arguments: ["--check-signature", package.path],
                    environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C"],
                    timeout: 120
                )
                guard Homebrew.isTrustedSignature(exitCode: check.exitCode, output: check.stdoutText) else {
                    throw SetupError.untrustedPackage
                }
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
            return package
        case .terminal:
            let script = folder.appendingPathComponent("Install Homebrew.command")
            try Data("#!/bin/bash\n\(Homebrew.installCommand)\n".utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            return script
        }
    }

    static func open(_ file: URL) throws {
        guard NSWorkspace.shared.open(file) else { throw SetupError.cannotOpen }
    }

    /// Чекає, поки користувач пройде інсталятор.
    static func waitUntilInstalled(_ method: Method, timeout: TimeInterval = 60 * 60) async throws -> URL {
        let started = Date()
        var firstSeen: Date?
        while Date().timeIntervalSince(started) < timeout {
            try await Task.sleep(for: .seconds(2))
            guard let brew = Homebrew.locate() else { continue }
            let seen = firstSeen ?? Date()
            firstSeen = seen
            // Файл brew з'являється раніше, ніж інсталятор завершує роботу; квитанція пакета — наприкінці.
            var finished = Date().timeIntervalSince(seen) > 30
            if !finished, method == .package {
                finished = await succeeds("/usr/sbin/pkgutil", ["--pkg-info", Homebrew.packageReceipt])
            }
            if finished, await succeeds(brew.path, ["--version"]) { return brew }
        }
        throw SetupError.timedOut
    }

    private static func succeeds(_ path: String, _ arguments: [String]) async -> Bool {
        let result = try? await ProcessRunner.run(
            executable: URL(fileURLWithPath: path),
            arguments: arguments,
            environment: Homebrew.environment(),
            timeout: 60
        )
        return result?.exitCode == 0
    }
}

/// Завантаження файлу з прогресом (0…1).
private final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let progress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var moveError: Error?

    private init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    static func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let delegate = FileDownloader(destination: destination, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    delegate.lock.withLock { delegate.continuation = continuation }
                    task.resume()
                }
            } onCancel: {
                task.cancel()
            }
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as HomebrewSetup.SetupError {
            throw error
        } catch {
            throw HomebrewSetup.SetupError.downloadFailed(error.localizedDescription)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Тимчасовий файл живе лише до кінця цього виклику.
        do {
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw HomebrewSetup.SetupError.downloadFailed("HTTP \(status)") }
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            lock.withLock { moveError = error }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (waiting, failure): (CheckedContinuation<Void, Error>?, Error?) = lock.withLock {
            defer { continuation = nil }
            return (continuation, error ?? moveError)
        }
        if let failure { waiting?.resume(throwing: failure) } else { waiting?.resume() }
    }
}
