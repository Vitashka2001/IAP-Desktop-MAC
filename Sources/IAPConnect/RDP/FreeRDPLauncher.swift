import Darwin
import Foundation
import Observation

/// Чим завершилася сесія FreeRDP.
enum FreeRDPOutcome: Equatable {
    /// Користувач закрив вікно або вийшов із Windows.
    case normal
    /// Сесію закрила сама програма (кнопка «Закрити RDP», вихід).
    case closedByApp
    /// Сервер відхилив логін/пароль — можна запитати їх знову.
    case authenticationFailed(String)
    case failed(String)
}

/// Запущені сесії FreeRDP (окремі процеси). Пароль передається тільки через stdin.
@MainActor
@Observable
final class FreeRDPSessions {
    struct Session: Identifiable {
        let id: UUID
        let instance: InstanceKey
        let pid: Int32
        let startedAt: Date
        /// Перші секунди після запуску (показуємо «Запускаю FreeRDP…»).
        var isStarting = true
    }

    private(set) var sessions: [UUID: Session] = [:]

    @ObservationIgnored private var processes: [UUID: Process] = [:]
    @ObservationIgnored private var closingByApp: Set<UUID> = []
    @ObservationIgnored private let log: EventLog
    /// Викликається після завершення кожної сесії (вже після видалення її зі списку).
    @ObservationIgnored var onSessionEnded: ((InstanceKey, FreeRDPOutcome) -> Void)?

    init(log: EventLog) {
        self.log = log
    }

    func count(for key: InstanceKey) -> Int {
        sessions.values.filter { $0.instance == key }.count
    }

    /// FreeRDP щойно запущено.
    func isStarting(_ key: InstanceKey) -> Bool {
        sessions.values.contains { $0.instance == key && $0.isStarting }
    }

    func launch(executable: URL, arguments: [String], instance key: InstanceKey) throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["/args-from:stdin"]
        process.environment = ProcessEnvironment.standard()

        let stdinPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stderrPipe
        process.standardError = stderrPipe

        // stderr збираємо у фоні — він потрібен тільки для пояснення помилки після завершення.
        let collector = OutputCollector()
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                collector.append(data)
            }
        }

        let sessionID = UUID()
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            Task { @MainActor [weak self] in
                // Даємо readabilityHandler дочитати залишок.
                try? await Task.sleep(for: .milliseconds(200))
                self?.finished(sessionID, key: key, status: status, output: collector.text)
            }
        }

        try process.run()

        let writer = stdinPipe.fileHandleForWriting
        do {
            try writer.write(contentsOf: FreeRDPArguments.stdinPayload(arguments))
            try writer.close()
        } catch {
            process.terminate()
            throw error
        }

        processes[sessionID] = process
        sessions[sessionID] = Session(id: sessionID, instance: key, pid: process.processIdentifier, startedAt: Date())
        markStarting(sessionID)
        log.info("[\(key.name)] FreeRDP: \(executable.lastPathComponent) \(FreeRDPArguments.redacted(arguments).joined(separator: " "))")
    }

    private func finished(_ id: UUID, key: InstanceKey, status: Int32, output: String) {
        processes.removeValue(forKey: id)
        sessions.removeValue(forKey: id)
        let outcome: FreeRDPOutcome
        if closingByApp.remove(id) != nil {
            outcome = .closedByApp
            log.info(String(localized: "[\(key.name)] Сесію FreeRDP закрито"))
        } else if let problem = FreeRDPErrorParser.describe(exitCode: status, stderr: output) {
            log.error("[\(key.name)] FreeRDP: \(problem)")
            outcome = FreeRDPErrorParser.isAuthenticationFailure(output) ? .authenticationFailed(problem) : .failed(problem)
        } else {
            log.info(String(localized: "[\(key.name)] Сесію FreeRDP завершено"))
            outcome = .normal
        }
        onSessionEnded?(key, outcome)
    }

    /// FreeRDP не повідомляє, коли вхід завершено (своє вікно він відкриває ще до підключення),
    /// тож стан «запуск» просто тримається кілька секунд; помилки приходять після завершення процесу.
    private func markStarting(_ id: UUID) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.sessions[id]?.isStarting = false
        }
    }

    /// Закриває всі сесії однієї ВМ.
    func terminate(for key: InstanceKey) {
        for (id, session) in sessions where session.instance == key {
            guard let process = processes[id], process.isRunning else { continue }
            closingByApp.insert(id)
            process.terminate()
        }
    }

    /// Для виходу з програми.
    func terminateAll() {
        for (id, process) in processes where process.isRunning {
            closingByApp.insert(id)
            process.terminate()
        }
    }
}

/// Потокобезпечний буфер з обмеженням розміру (зберігаємо тільки хвіст).
private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let limit = 64 * 1024

    func append(_ chunk: Data) {
        lock.withLock {
            data.append(chunk)
            if data.count > limit {
                data.removeFirst(data.count - limit)
            }
        }
    }

    var text: String {
        lock.withLock { String(decoding: data, as: UTF8.self) }
    }
}
