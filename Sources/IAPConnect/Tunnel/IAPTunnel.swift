import Darwin
import Foundation
import Observation

enum TunnelState: Equatable, Sendable {
    case stopped
    case connecting
    case connected
    case failed(String)

    /// Тунель запущено або запускається (процес gcloud живий чи має бути живим).
    var isActive: Bool {
        switch self {
        case .connecting, .connected: return true
        case .stopped, .failed: return false
        }
    }

    var title: String {
        switch self {
        case .stopped: return "Не підключено"
        case .connecting: return "Підключається…"
        case .connected: return "Підключено"
        case .failed: return "Помилка"
        }
    }
}

enum TunnelError: LocalizedError {
    case noFreePort
    case failed(String)
    case stopped

    var errorDescription: String? {
        switch self {
        case .noFreePort: return "Не знайдено вільного локального порту"
        case .failed(let message): return message
        case .stopped: return "Тунель закрито"
        }
    }
}

/// Один IAP-тунель до однієї ВМ: дочірній процес `gcloud compute start-iap-tunnel`.
@MainActor
@Observable
final class IAPTunnel: Identifiable {
    typealias PortProvider = @MainActor (_ preferred: UInt16?) -> UInt16?

    let key: InstanceKey
    let remotePort: Int
    let connectTimeout: TimeInterval

    private(set) var localPort: UInt16
    private(set) var state: TunnelState = .stopped
    private(set) var reconnectCount = 0
    private(set) var connectedAt: Date?

    nonisolated var id: InstanceKey { key }

    @ObservationIgnored private let gcloud: GCloudClient
    @ObservationIgnored private let log: EventLog
    @ObservationIgnored private let portProvider: PortProvider
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var outputTask: Task<Void, Never>?
    @ObservationIgnored private var readinessTask: Task<Void, Never>?
    @ObservationIgnored private var lineBuffer = LineBuffer()
    @ObservationIgnored private var recentErrors: [String] = []
    @ObservationIgnored private var recentLines: [String] = []
    /// Збільшується на кожен запуск процесу, щоб ігнорувати події від старих процесів.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var stopRequested = false

    init(
        key: InstanceKey,
        remotePort: Int,
        localPort: UInt16,
        connectTimeout: TimeInterval,
        gcloud: GCloudClient,
        log: EventLog,
        portProvider: @escaping PortProvider
    ) {
        self.key = key
        self.remotePort = remotePort
        self.localPort = localPort
        self.connectTimeout = connectTimeout
        self.gcloud = gcloud
        self.log = log
        self.portProvider = portProvider
    }

    var processIdentifier: Int32? { process?.isRunning == true ? process?.processIdentifier : nil }

    // MARK: - Керування

    func start() {
        guard !state.isActive else { return }
        stopRequested = false
        launch()
    }

    /// Закрити тунель (SIGTERM, а через 3 с — SIGKILL, якщо процес ще живий).
    func stop() {
        stopRequested = true
        readinessTask?.cancel()
        readinessTask = nil
        connectedAt = nil
        if state != .stopped {
            log.info("[\(key.name)] Закриваю тунель (порт \(localPort))")
        }
        state = .stopped

        guard let process, process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        Task {
            try? await Task.sleep(for: .seconds(3))
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    /// Синхронне завершення для виходу з програми: SIGTERM, чекаємо до `grace`, далі SIGKILL.
    func terminateSynchronously(grace: TimeInterval = 1.5) {
        stopRequested = true
        readinessTask?.cancel()
        state = .stopped
        guard let process, process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(grace)
        while process.isRunning && Date() < deadline {
            usleep(50_000)
        }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    /// Чекає, поки тунель стане готовим (або впаде).
    func waitUntilReady() async throws {
        while state == .connecting {
            try await Task.sleep(for: .milliseconds(200))
        }
        switch state {
        case .connected: return
        case .failed(let message): throw TunnelError.failed(message)
        case .stopped, .connecting: throw TunnelError.stopped
        }
    }

    // MARK: - Запуск процесу

    private func launch() {
        if !PortAllocator.isFree(localPort) {
            guard let newPort = portProvider(nil) else {
                fail(TunnelError.noFreePort.localizedDescription)
                return
            }
            log.warning("[\(key.name)] Порт \(localPort) зайнятий, використовую \(newPort)")
            localPort = newPort
        }

        generation += 1
        let currentGeneration = generation
        recentErrors = []
        recentLines = []
        lineBuffer = LineBuffer()
        state = .connecting

        let arguments = GCloudClient.tunnelArguments(key: key, remotePort: remotePort, localPort: localPort)
        let process = Process()
        process.executableURL = gcloud.executable
        process.arguments = arguments
        process.environment = ProcessEnvironment.standard()
        process.standardInput = FileHandle.nullDevice

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        // Вивід — через AsyncStream, щоб рядки оброблялися на MainActor у правильному порядку.
        let (stream, continuation) = AsyncStream<String>.makeStream()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
            } else {
                continuation.yield(String(decoding: data, as: UTF8.self))
            }
        }
        outputTask = Task { [weak self] in
            for await chunk in stream {
                self?.consume(chunk, generation: currentGeneration)
            }
            self?.flushOutput(generation: currentGeneration)
        }

        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            Task { @MainActor [weak self] in
                await self?.processExited(status: status, generation: currentGeneration)
            }
        }

        log.info("[\(key.name)] Старт тунелю: gcloud \(arguments.joined(separator: " "))")
        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            continuation.finish()
            fail("Не вдалося запустити gcloud: \(error.localizedDescription)")
            return
        }
        self.process = process
        startReadinessWatch(generation: currentGeneration)
    }

    /// Готовність: рядок «Listening on port» у stderr (основне) або TCP-перевірка (резерв), з таймаутом.
    private func startReadinessWatch(generation currentGeneration: Int) {
        readinessTask?.cancel()
        let started = Date()
        let timeout = connectTimeout
        readinessTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, self.generation == currentGeneration, self.state == .connecting else { return }

                let elapsed = Date().timeIntervalSince(started)
                if elapsed > 2, PortAllocator.isListening(port: self.localPort) {
                    self.markConnected(source: "TCP-перевірка")
                    return
                }
                if elapsed > timeout {
                    let details = self.recentErrors.last.map { ": \($0)" } ?? ""
                    self.fail("Тунель не відкрився за \(Int(timeout)) с\(details)")
                    self.process?.terminate()
                    return
                }
            }
        }
    }

    private func consume(_ chunk: String, generation currentGeneration: Int) {
        guard currentGeneration == generation else { return }
        for line in lineBuffer.append(chunk) {
            handle(line: line)
        }
    }

    private func flushOutput(generation currentGeneration: Int) {
        guard currentGeneration == generation, let rest = lineBuffer.flush() else { return }
        handle(line: rest)
    }

    private func handle(line: String) {
        guard let event = TunnelOutputParser.parse(line: line) else { return }
        switch event {
        case .listening(let port):
            log.add(.gcloud, "[\(key.name)] \(line.trimmingCharacters(in: .whitespaces))")
            if port == localPort, state == .connecting {
                markConnected(source: "gcloud")
            }
        case .error(let message):
            recentErrors.append(message)
            recentErrors = Array(recentErrors.suffix(5))
            log.error("[\(key.name)] gcloud: \(message)")
        case .other(let text):
            recentLines.append(text)
            recentLines = Array(recentLines.suffix(5))
            log.add(.gcloud, "[\(key.name)] \(text)")
        }
    }

    private func markConnected(source: String) {
        readinessTask?.cancel()
        readinessTask = nil
        state = .connected
        connectedAt = Date()
        log.success("[\(key.name)] Тунель готовий: 127.0.0.1:\(localPort) → \(key.name):\(remotePort) (\(source))")
    }

    private func processExited(status: Int32, generation currentGeneration: Int) async {
        // Дочитуємо вивід, щоб мати повний текст помилки.
        await outputTask?.value
        guard currentGeneration == generation else { return }
        process = nil
        readinessTask?.cancel()
        readinessTask = nil

        if stopRequested {
            state = .stopped
            log.info("[\(key.name)] Процес тунелю завершено")
            return
        }

        let reason = recentErrors.last ?? recentLines.last ?? "gcloud завершився з кодом \(status)"
        switch state {
        case .connecting:
            fail(reason)
        case .connected:
            connectedAt = nil
            fail("Тунель неочікувано завершився: \(reason)")
        case .stopped, .failed:
            break
        }
    }

    private func fail(_ message: String) {
        readinessTask?.cancel()
        readinessTask = nil
        connectedAt = nil
        state = .failed(message)
        log.error("[\(key.name)] \(message)")
    }
}
