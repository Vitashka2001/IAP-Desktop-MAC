import Darwin
import Foundation
import Observation

enum TunnelState: Equatable, Sendable {
    case stopped
    case connecting
    case connected
    /// Тунель упав після успішного підключення; `retryIn` — секунд до наступної спроби (0 — спроба триває).
    case reconnecting(attempt: Int, retryIn: Int)
    case failed(String)

    /// Тунель запущено або запускається (процес gcloud живий чи має бути живим).
    var isActive: Bool {
        switch self {
        case .connecting, .connected, .reconnecting: return true
        case .stopped, .failed: return false
        }
    }

    /// Чекаємо готовності тунелю (перший запуск або перепідключення).
    var isPending: Bool {
        switch self {
        case .connecting, .reconnecting: return true
        default: return false
        }
    }

    var title: String {
        switch self {
        case .stopped: return String(localized: "Не підключено")
        case .connecting: return String(localized: "Підключається…")
        case .connected: return String(localized: "Підключено")
        case .reconnecting(let attempt, let retryIn):
            return retryIn > 0
                ? String(localized: "Перепідключення через \(retryIn) с (спроба \(attempt))")
                : String(localized: "Перепідключення (спроба \(attempt))…")
        case .failed: return String(localized: "Помилка")
        }
    }
}

enum TunnelError: LocalizedError {
    case noFreePort
    case failed(String)
    case stopped

    var errorDescription: String? {
        switch self {
        case .noFreePort: return String(localized: "Не знайдено вільного локального порту")
        case .failed(let message): return message
        case .stopped: return String(localized: "Тунель закрито")
        }
    }
}

/// Політика автоперепідключення: затримки 1, 2, 5, 10 с (далі по 10 с), обмежена кількість спроб поспіль.
struct ReconnectPolicy: Sendable, Equatable {
    var delays: [Int] = [1, 2, 5, 10]
    var maxConsecutiveAttempts = 30

    static let `default` = ReconnectPolicy()

    func delay(forAttempt attempt: Int) -> Int {
        guard !delays.isEmpty else { return 0 }
        return delays[min(max(attempt - 1, 0), delays.count - 1)]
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
    let autoReconnect: Bool
    let reconnectPolicy: ReconnectPolicy

    private(set) var localPort: UInt16
    private(set) var state: TunnelState = .stopped
    /// Скільки разів тунель перезапускався автоматично.
    private(set) var reconnectCount = 0
    private(set) var connectedAt: Date?

    nonisolated var id: InstanceKey { key }

    @ObservationIgnored private let gcloud: GCloudClient
    @ObservationIgnored private let log: EventLog
    @ObservationIgnored private let portProvider: PortProvider
    @ObservationIgnored private let onAuthProblem: @MainActor (String) -> Void
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var outputTask: Task<Void, Never>?
    @ObservationIgnored private var readinessTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var lineBuffer = LineBuffer()
    @ObservationIgnored private var recentErrors: [String] = []
    @ObservationIgnored private var recentLines: [String] = []
    /// Збільшується на кожен запуск процесу, щоб ігнорувати події від старих процесів.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var stopRequested = false
    /// Номер поточної спроби перепідключення (0 — звичайний запуск).
    @ObservationIgnored private var reconnectAttempt = 0
    /// Причина, яку треба показати після завершення процесу (наприклад, таймаут готовності).
    @ObservationIgnored private var pendingFailureReason: String?

    init(
        key: InstanceKey,
        remotePort: Int,
        localPort: UInt16,
        connectTimeout: TimeInterval,
        autoReconnect: Bool = true,
        reconnectPolicy: ReconnectPolicy = .default,
        gcloud: GCloudClient,
        log: EventLog,
        onAuthProblem: @escaping @MainActor (String) -> Void = { _ in },
        portProvider: @escaping PortProvider
    ) {
        self.key = key
        self.remotePort = remotePort
        self.localPort = localPort
        self.connectTimeout = connectTimeout
        self.autoReconnect = autoReconnect
        self.reconnectPolicy = reconnectPolicy
        self.gcloud = gcloud
        self.log = log
        self.portProvider = portProvider
        self.onAuthProblem = onAuthProblem
    }

    var processIdentifier: Int32? { process?.isRunning == true ? process?.processIdentifier : nil }

    // MARK: - Керування

    func start() {
        guard !state.isActive else { return }
        stopRequested = false
        reconnectAttempt = 0
        launch()
    }

    /// Закрити тунель (SIGTERM, а через 3 с — SIGKILL, якщо процес ще живий).
    func stop() {
        stopRequested = true
        cancelTimers()
        reconnectAttempt = 0
        connectedAt = nil
        if state != .stopped {
            log.info(String(localized: "[\(key.name)] Закриваю тунель (порт \(String(localPort)))"))
        }
        state = .stopped
        terminateProcess()
    }

    /// Синхронне завершення для виходу з програми: SIGTERM, чекаємо до `grace`, далі SIGKILL.
    func terminateSynchronously(grace: TimeInterval = 1.5) {
        stopRequested = true
        cancelTimers()
        state = .stopped
        guard let process, process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(grace)
        while process.isRunning && Date() < deadline {
            usleep(50_000)
        }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    /// Чекає, поки тунель стане готовим (або остаточно впаде).
    func waitUntilReady() async throws {
        while state.isPending {
            try await Task.sleep(for: .milliseconds(200))
        }
        switch state {
        case .connected: return
        case .failed(let message): throw TunnelError.failed(message)
        case .stopped, .connecting, .reconnecting: throw TunnelError.stopped
        }
    }

    // MARK: - Запуск процесу

    private func launch() {
        if !PortAllocator.isFree(localPort) {
            guard let newPort = portProvider(nil) else {
                fail(TunnelError.noFreePort.localizedDescription)
                return
            }
            log.warning(String(localized: "[\(key.name)] Порт \(String(localPort)) зайнятий, використовую \(String(newPort))"))
            localPort = newPort
        }

        generation += 1
        let currentGeneration = generation
        recentErrors = []
        recentLines = []
        lineBuffer = LineBuffer()
        pendingFailureReason = nil
        state = reconnectAttempt > 0 ? .reconnecting(attempt: reconnectAttempt, retryIn: 0) : .connecting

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

        if reconnectAttempt == 0 {
            log.info(String(localized: "[\(key.name)] Старт тунелю: gcloud \(arguments.joined(separator: " "))"))
        }
        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            continuation.finish()
            fail(String(localized: "Не вдалося запустити gcloud: \(error.localizedDescription)"))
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
                guard let self, self.generation == currentGeneration, self.state.isPending else { return }

                let elapsed = Date().timeIntervalSince(started)
                if elapsed > 2, PortAllocator.isListening(port: self.localPort) {
                    self.markConnected(source: String(localized: "TCP-перевірка"))
                    return
                }
                if elapsed > timeout {
                    let details = self.recentErrors.last.map { ": \($0)" } ?? ""
                    // Процес завершуємо, а рішення (помилка чи наступна спроба) приймає processExited.
                    self.pendingFailureReason = String(localized: "Тунель не відкрився за \(Int(timeout)) с\(details)")
                    self.terminateProcess()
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
        // Тунель може жити далі, але нові RDP-з'єднання через нього вже не відкриються.
        if GCloudErrorParser.isAuthExpired(line) {
            onAuthProblem(line)
        }
        guard let event = TunnelOutputParser.parse(line: line) else { return }
        switch event {
        case .listening(let port):
            log.add(.gcloud, "[\(key.name)] \(line.trimmingCharacters(in: .whitespaces))")
            if port == localPort, state.isPending {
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
        if reconnectAttempt > 0 {
            log.success(String(localized: "[\(key.name)] Тунель відновлено: 127.0.0.1:\(String(localPort)) (спроба \(reconnectAttempt))"))
        } else {
            log.success(String(localized: "[\(key.name)] Тунель готовий: 127.0.0.1:\(String(localPort)) → \(key.name):\(String(remotePort)) (\(source))"))
        }
        reconnectAttempt = 0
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
            log.info(String(localized: "[\(key.name)] Процес тунелю завершено"))
            return
        }

        let reason = pendingFailureReason
            ?? recentErrors.last
            ?? recentLines.last
            ?? String(localized: "gcloud завершився з кодом \(status)")
        pendingFailureReason = nil

        let wasConnected = state == .connected
        let wasReconnecting = reconnectAttempt > 0
        connectedAt = nil

        if autoReconnect, wasConnected || wasReconnecting {
            scheduleReconnect(after: reason)
        } else if wasConnected {
            fail(String(localized: "Тунель неочікувано завершився: \(reason)"))
        } else {
            fail(reason)
        }
    }

    private func scheduleReconnect(after reason: String) {
        reconnectAttempt += 1
        guard reconnectAttempt <= reconnectPolicy.maxConsecutiveAttempts else {
            let attempts = reconnectAttempt - 1
            reconnectAttempt = 0
            fail(String(localized: "Не вдалося перепідключитися після \(attempts) спроб: \(reason)"))
            return
        }

        let attempt = reconnectAttempt
        let delay = reconnectPolicy.delay(forAttempt: attempt)
        state = .reconnecting(attempt: attempt, retryIn: delay)
        log.warning(String(localized: "[\(key.name)] Тунель упав (\(reason)). Перепідключення через \(delay) с, спроба \(attempt)"))

        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            // Зворотний відлік — щоб в інтерфейсі було видно, коли буде наступна спроба.
            for remaining in stride(from: delay, to: 0, by: -1) {
                guard let self, !Task.isCancelled, case .reconnecting = self.state else { return }
                self.state = .reconnecting(attempt: attempt, retryIn: remaining)
                try? await Task.sleep(for: .seconds(1))
            }
            guard let self, !Task.isCancelled, !self.stopRequested, case .reconnecting = self.state else { return }
            self.reconnectCount += 1
            self.launch()
        }
    }

    private func fail(_ message: String) {
        cancelTimers()
        connectedAt = nil
        state = .failed(message)
        log.error("[\(key.name)] \(message)")
    }

    private func cancelTimers() {
        readinessTask?.cancel()
        readinessTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
    }

    private func terminateProcess() {
        guard let process, process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        Task {
            try? await Task.sleep(for: .seconds(3))
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}
