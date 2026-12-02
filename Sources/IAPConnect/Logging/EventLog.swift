import Foundation
import Observation
import os

enum LogLevel: String, Sendable, CaseIterable {
    case info
    case success
    case warning
    case error
    /// Сирий вивід gcloud (stderr тунелю).
    case gcloud
}

struct LogEntry: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let level: LogLevel
    let message: String
}

/// Журнал подій, що показується внизу вікна і пишеться у файл
/// `~/Library/Logs/IAPConnect/iapconnect.log`. Ніколи не пишіть сюди паролі.
@MainActor
@Observable
final class EventLog {
    private(set) var entries: [LogEntry] = []
    let maxEntries: Int

    @ObservationIgnored
    private let logger = Logger(subsystem: "io.github.vitashka2001.iapconnect", category: "events")

    /// `IAPCONNECT_LOG_STDERR=1` — дублювати журнал у stderr (для діагностики з терміналу).
    @ObservationIgnored
    private let mirrorToStderr = ProcessInfo.processInfo.environment["IAPCONNECT_LOG_STDERR"] == "1"

    @ObservationIgnored
    private let fileWriter: LogFileWriter?

    /// - Parameter fileURL: `nil` — не писати у файл (тести).
    init(maxEntries: Int = 2000, fileURL: URL? = nil) {
        self.maxEntries = maxEntries
        self.fileWriter = fileURL.map { LogFileWriter(url: $0) }
    }

    /// Журнал програми з записом у `~/Library/Logs/IAPConnect/iapconnect.log`.
    static func application() -> EventLog {
        EventLog(fileURL: LogFileWriter.defaultURL)
    }

    var fileURL: URL? { fileWriter?.url }

    func add(_ level: LogLevel, _ message: String) {
        let entry = LogEntry(date: Date(), level: level, message: message)
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        let line = Self.format(entry)
        fileWriter?.append(line)
        if mirrorToStderr {
            FileHandle.standardError.write(Data("[\(level.rawValue)] \(message)\n".utf8))
        }
        switch level {
        case .error: logger.error("\(message, privacy: .public)")
        case .warning: logger.warning("\(message, privacy: .public)")
        default: logger.info("\(message, privacy: .public)")
        }
    }

    func info(_ message: String) { add(.info, message) }
    func success(_ message: String) { add(.success, message) }
    func warning(_ message: String) { add(.warning, message) }
    func error(_ message: String) { add(.error, message) }

    func clear() { entries.removeAll() }

    static func format(_ entry: LogEntry) -> String {
        let stamp = entry.date.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
            timeZone: .current,
            calendar: .current
        ))
        return "\(stamp) [\(entry.level.rawValue)] \(entry.message)"
    }

    func plainText(levels: Set<LogLevel> = Set(LogLevel.allCases)) -> String {
        entries.filter { levels.contains($0.level) }.map(Self.format).joined(separator: "\n")
    }
}

/// Дописує рядки у файл на фоновій черзі; при перевищенні розміру файл ротується в `.1`.
final class LogFileWriter: @unchecked Sendable {
    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/IAPConnect", isDirectory: true)
            .appendingPathComponent("iapconnect.log")
    }

    let url: URL
    private let maxBytes: Int
    private let queue = DispatchQueue(label: "io.github.vitashka2001.iapconnect.logfile")
    private var handle: FileHandle?

    init(url: URL, maxBytes: Int = 5 * 1024 * 1024) {
        self.url = url
        self.maxBytes = maxBytes
    }

    func append(_ line: String) {
        let data = Data((line + "\n").utf8)
        queue.async { [self] in
            do {
                try openIfNeeded()
                try handle?.write(contentsOf: data)
                if let size = try handle?.offset(), size > UInt64(maxBytes) {
                    rotate()
                }
            } catch {
                handle = nil
            }
        }
    }

    /// Дочекатися запису всіх рядків (для тестів).
    func flush() {
        queue.sync {}
    }

    private func openIfNeeded() throws {
        guard handle == nil else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let h = try FileHandle(forWritingTo: url)
        try h.seekToEnd()
        handle = h
    }

    private func rotate() {
        try? handle?.close()
        handle = nil
        let rotated = url.appendingPathExtension("1")
        try? FileManager.default.removeItem(at: rotated)
        try? FileManager.default.moveItem(at: url, to: rotated)
    }
}
