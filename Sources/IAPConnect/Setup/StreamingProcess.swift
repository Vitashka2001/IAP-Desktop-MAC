import Foundation

/// Розбиває потік байтів на рядки; `\r` (індикатори прогресу) теж завершує рядок.
struct LineSplitter {
    private var buffer = Data()

    mutating func append(_ data: Data) -> [String] {
        buffer.append(data)
        var lines: [String] = []
        while let index = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            appendLine(buffer[buffer.startIndex..<index], to: &lines)
            buffer.removeSubrange(buffer.startIndex...index)
        }
        return lines
    }

    mutating func finish() -> [String] {
        var lines: [String] = []
        appendLine(buffer[...], to: &lines)
        buffer.removeAll()
        return lines
    }

    private func appendLine(_ data: Data, to lines: inout [String]) {
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { lines.append(text) }
    }
}

/// Довгий процес, вивід якого (stdout і stderr разом) приходить рядками по ходу роботи.
/// Скасування Task зупиняє всю групу процесів: brew запускає curl, ruby тощо.
enum StreamingProcess {
    private final class Handle: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelledFlag = false
        /// Процес очолює власну групу. Інакше групі сигналити не можна: його отримала б і наша програма.
        private var leadsGroup = false

        var cancelled: Bool { lock.withLock { cancelledFlag } }

        func attach(_ process: Process) {
            let stopNow = lock.withLock {
                self.process = process
                leadsGroup = getpgid(process.processIdentifier) == process.processIdentifier
                return cancelledFlag
            }
            if stopNow { stop(process) }
        }

        func cancel() {
            let target: Process? = lock.withLock {
                cancelledFlag = true
                return process
            }
            if let target { stop(target) }
        }

        /// Після завершення brew: нащадки, які проігнорували SIGINT (наприклад, фонові завантаження).
        func terminateLeftovers(of pid: pid_t) {
            if lock.withLock({ cancelledFlag && leadsGroup }) { kill(-pid, SIGTERM) }
        }

        /// SIGINT (як Ctrl+C — brew прибирає за собою), а якщо не допомогло — SIGTERM.
        private func stop(_ process: Process) {
            guard process.isRunning else { return }
            let target = lock.withLock { leadsGroup } ? -process.processIdentifier : process.processIdentifier
            kill(target, SIGINT)
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                if process.isRunning { kill(target, SIGTERM) }
            }
        }
    }

    private final class SplitterBox: @unchecked Sendable {
        var splitter = LineSplitter()
    }

    static func run(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> Int32 {
        let handle = Handle()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    let process = Process()
                    let pipe = Pipe()
                    process.executableURL = executable
                    process.arguments = arguments
                    process.environment = environment
                    process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
                    process.standardInput = FileHandle.nullDevice
                    process.standardOutput = pipe
                    process.standardError = pipe

                    do {
                        try process.run()
                    } catch {
                        continuation.resume(throwing: ProcessError.launchFailed(error.localizedDescription))
                        return
                    }
                    handle.attach(process)

                    let box = SplitterBox()
                    let reading = DispatchGroup()
                    reading.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        let reader = pipe.fileHandleForReading
                        while true {
                            let data = reader.availableData
                            if data.isEmpty { break }
                            box.splitter.append(data).forEach(onLine)
                        }
                        box.splitter.finish().forEach(onLine)
                        reading.leave()
                    }

                    process.waitUntilExit()
                    handle.terminateLeftovers(of: process.processIdentifier)
                    // Фоновий нащадок може тримати канал відкритим — довго на нього не чекаємо.
                    _ = reading.wait(timeout: .now() + 2)

                    if handle.cancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: process.terminationStatus)
                    }
                }
            }
        } onCancel: {
            handle.cancel()
        }
    }
}
