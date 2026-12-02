import Darwin
import Foundation
import Observation

/// Запущені сесії FreeRDP (окремі процеси). Пароль передається тільки через stdin.
@MainActor
@Observable
final class FreeRDPSessions {
    struct Session: Identifiable {
        let id = UUID()
        let instance: InstanceKey
        let pid: Int32
        let startedAt: Date
    }

    private(set) var sessions: [UUID: Session] = [:]

    @ObservationIgnored private var processes: [UUID: Process] = [:]
    @ObservationIgnored private let log: EventLog

    init(log: EventLog) {
        self.log = log
    }

    func count(for key: InstanceKey) -> Int {
        sessions.values.filter { $0.instance == key }.count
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
        sessions[sessionID] = Session(instance: key, pid: process.processIdentifier, startedAt: Date())
        log.info("[\(key.name)] FreeRDP: \(executable.lastPathComponent) \(FreeRDPArguments.redacted(arguments).joined(separator: " "))")
    }

    private func finished(_ id: UUID, key: InstanceKey, status: Int32, output: String) {
        processes.removeValue(forKey: id)
        sessions.removeValue(forKey: id)
        if let problem = FreeRDPErrorParser.describe(exitCode: status, stderr: output) {
            log.error("[\(key.name)] FreeRDP: \(problem)")
        } else {
            log.info("[\(key.name)] Сесію FreeRDP завершено")
        }
    }

    /// Для виходу з програми.
    func terminateAll() {
        for process in processes.values where process.isRunning {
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
