import Foundation

/// Результат завершеного дочірнього процесу.
struct ProcessResult: Sendable {
    let exitCode: Int32
    let stdout: Data
    let stderr: String

    var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
}

enum ProcessError: LocalizedError, Equatable {
    case launchFailed(String)
    case timedOut(seconds: Int)
    case failed(code: Int32, message: String)

    var errorDescription: String? {
        switch self {
        case .launchFailed(let message):
            return String(localized: "Не вдалося запустити процес: \(message)")
        case .timedOut(let seconds):
            return String(localized: "Перевищено час очікування (\(seconds) с)")
        case .failed(_, let message):
            return message
        }
    }
}

/// Оточення для дочірніх процесів.
///
/// GUI-програми на macOS стартують з мінімальним PATH (`/usr/bin:/bin:/usr/sbin:/sbin`),
/// тож додаємо типові каталоги Homebrew / Google Cloud SDK / python.org.
enum ProcessEnvironment {
    static func standard(base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = base
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let preferred = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/google-cloud-sdk/bin",
            "/Library/Frameworks/Python.framework/Versions/Current/bin",
        ]
        let system = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let existing = (env["PATH"] ?? "").split(separator: ":").map(String.init)

        var seen = Set<String>()
        let path = (preferred + existing + system).filter { !$0.isEmpty && seen.insert($0).inserted }
        env["PATH"] = path.joined(separator: ":")

        // gcloud ніколи не повинен чекати відповіді в stdin.
        env["CLOUDSDK_CORE_DISABLE_PROMPTS"] = "1"
        // Щоб stderr тунелю приходив рядок за рядком, а не блоками.
        env["PYTHONUNBUFFERED"] = "1"
        return env
    }
}

/// Потокобезпечна обгортка для керування процесом з інших потоків (таймаут / скасування).
private final class ProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var timedOutFlag = false
    private var cancelledFlag = false

    func attach(_ process: Process) {
        let terminateNow: Bool = lock.withLock {
            self.process = process
            return cancelledFlag
        }
        if terminateNow { process.terminate() }
    }

    func terminate(becauseOfTimeout: Bool) {
        let target: Process? = lock.withLock {
            if becauseOfTimeout { timedOutFlag = true } else { cancelledFlag = true }
            return process
        }
        if let target, target.isRunning { target.terminate() }
    }

    var timedOut: Bool { lock.withLock { timedOutFlag } }
    var cancelled: Bool { lock.withLock { cancelledFlag } }
}

private final class DataBox: @unchecked Sendable {
    var data = Data()
}

enum ProcessRunner {
    /// Запускає процес і чекає завершення, збираючи stdout/stderr.
    /// Підтримує таймаут і скасування Task (процес отримує SIGTERM).
    static func run(
        executable: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ProcessResult {
        let handle = ProcessHandle()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    let process = Process()
                    process.executableURL = executable
                    process.arguments = arguments
                    process.environment = environment ?? ProcessEnvironment.standard()
                    process.standardInput = FileHandle.nullDevice

                    let outPipe = Pipe()
                    let errPipe = Pipe()
                    process.standardOutput = outPipe
                    process.standardError = errPipe

                    do {
                        try process.run()
                    } catch {
                        continuation.resume(throwing: ProcessError.launchFailed(error.localizedDescription))
                        return
                    }
                    handle.attach(process)

                    if let timeout {
                        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                            handle.terminate(becauseOfTimeout: true)
                        }
                    }

                    // Читаємо обидва канали паралельно, щоб не заблокуватися на переповненому буфері.
                    let errBox = DataBox()
                    let group = DispatchGroup()
                    group.enter()
                    DispatchQueue.global().async {
                        errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.wait()
                    process.waitUntilExit()

                    if handle.timedOut {
                        continuation.resume(throwing: ProcessError.timedOut(seconds: Int(timeout ?? 0)))
                    } else if handle.cancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: ProcessResult(
                            exitCode: process.terminationStatus,
                            stdout: outData,
                            stderr: String(decoding: errBox.data, as: UTF8.self)
                        ))
                    }
                }
            }
        } onCancel: {
            handle.terminate(becauseOfTimeout: false)
        }
    }
}
