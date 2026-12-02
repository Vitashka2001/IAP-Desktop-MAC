import Darwin
import Foundation

/// Тунелі gcloud, що лишилися після аварійного завершення програми (батьківський процес — launchd, PID 1).
///
/// Шукаємо тільки процеси поточного користувача з точним шаблоном аргументів, який формує ця програма
/// (`start-iap-tunnel` + `--local-host-port=127.0.0.1:`). Тунелі, запущені вручну з терміналу,
/// мають батьком шел, тож не зачіпаються.
enum OrphanTunnels {
    struct Entry: Equatable, Sendable {
        let pid: Int32
        let port: UInt16?
        let instance: String?
    }

    static func parse(psOutput: String) -> [Entry] {
        psOutput.split(whereSeparator: \.isNewline).compactMap { rawLine in
            let parts = rawLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]), let ppid = Int32(parts[1]), ppid == 1 else { return nil }
            let command = String(parts[2])
            guard command.contains("start-iap-tunnel"), command.contains("--local-host-port=127.0.0.1:") else { return nil }

            let tokens = command.split(separator: " ").map(String.init)
            let port = tokens
                .first { $0.hasPrefix("--local-host-port=127.0.0.1:") }
                .flatMap { UInt16($0.dropFirst("--local-host-port=127.0.0.1:".count)) }
            let instance = tokens.firstIndex(of: "start-iap-tunnel").flatMap { index in
                tokens.indices.contains(index + 1) ? tokens[index + 1] : nil
            }
            return Entry(pid: pid, port: port, instance: instance)
        }
    }

    static func find() async -> [Entry] {
        let uid = String(getuid())
        guard let result = try? await ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/ps"),
            arguments: ["-U", uid, "-o", "pid=,ppid=,command="],
            timeout: 10
        ), result.exitCode == 0 else { return [] }
        return parse(psOutput: result.stdoutText)
    }

    static func terminate(_ entries: [Entry]) {
        for entry in entries {
            kill(entry.pid, SIGTERM)
        }
    }
}
