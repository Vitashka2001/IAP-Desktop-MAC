import Foundation
import Observation
import os

enum LogLevel: String, Sendable {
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

/// Журнал подій, що показується внизу вікна. Ніколи не пишіть сюди паролі.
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

    init(maxEntries: Int = 2000) {
        self.maxEntries = maxEntries
    }

    func add(_ level: LogLevel, _ message: String) {
        entries.append(LogEntry(date: Date(), level: level, message: message))
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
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

    var plainText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return entries
            .map { "\(formatter.string(from: $0.date)) [\($0.level.rawValue)] \($0.message)" }
            .joined(separator: "\n")
    }
}
