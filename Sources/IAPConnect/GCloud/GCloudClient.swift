import Foundation

/// Обгортка над gcloud CLI: кожен виклик — окремий дочірній процес.
struct GCloudClient: Sendable {
    let executable: URL

    // MARK: - Загальний запуск

    @discardableResult
    func run(_ arguments: [String], timeout: TimeInterval = 90) async throws -> ProcessResult {
        let result = try await ProcessRunner.run(executable: executable, arguments: arguments, timeout: timeout)
        guard result.exitCode == 0 else {
            throw ProcessError.failed(
                code: result.exitCode,
                message: GCloudErrorParser.message(from: result.stderr, exitCode: result.exitCode)
            )
        }
        return result
    }

    func decode<T: Decodable>(_ type: T.Type, _ arguments: [String], timeout: TimeInterval = 90) async throws -> T {
        let result = try await run(arguments + ["--format=json"], timeout: timeout)
        do {
            return try JSONDecoder().decode(T.self, from: result.stdout)
        } catch {
            throw ProcessError.failed(code: 0, message: String(localized: "Не вдалося розібрати відповідь gcloud: \(error.localizedDescription)"))
        }
    }

    // MARK: - Команди

    /// Версія SDK; заодно перевіряє, що gcloud взагалі запускається (Python тощо).
    func version() async throws -> String {
        let info = try await decode([String: String].self, ["version"], timeout: 60)
        return info["Google Cloud SDK"] ?? info.values.first ?? "?"
    }

    func accounts() async throws -> [GCloudAccount] {
        try await decode([GCloudAccount].self, ["auth", "list"])
    }

    /// `gcloud auth login` відкриває браузер і чекає завершення OAuth-потоку.
    func login() async throws {
        try await run(["auth", "login", "--brief"], timeout: 600)
    }

    /// Перевіряє, що вхід ще дійсний: gcloud за потреби оновлює токен доступу.
    /// `--format=none` — токен не потрапляє навіть у наш stdout.
    func checkAuth() async throws {
        try await run(["auth", "print-access-token", "--format=none"], timeout: 60)
    }

    func setActiveAccount(_ account: String) async throws {
        try await run(["config", "set", "account", account])
    }

    func projects() async throws -> [GCloudProject] {
        try await decode([GCloudProject].self, ["projects", "list", "--sort-by=projectId"], timeout: 120)
    }

    /// Проєкт із `gcloud config` (може бути не задано).
    func configuredProject() async -> String? {
        guard let result = try? await run(["config", "get-value", "project"], timeout: 30) else { return nil }
        let value = result.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || value == "(unset)" ? nil : value
    }

    func instances(project: String) async throws -> [ComputeInstance] {
        try await decode(
            [ComputeInstance].self,
            ["compute", "instances", "list", "--project", project, "--sort-by=name"],
            timeout: 120
        )
    }

    // MARK: - IAP-тунель

    /// Аргументи `gcloud compute start-iap-tunnel`. Слухаємо тільки на 127.0.0.1.
    static func tunnelArguments(key: InstanceKey, remotePort: Int, localPort: UInt16) -> [String] {
        [
            "compute", "start-iap-tunnel", key.name, String(remotePort),
            "--local-host-port=127.0.0.1:\(localPort)",
            "--zone", key.zone,
            "--project", key.project,
        ]
    }
}

/// Витягує зрозуміле повідомлення про помилку зі stderr gcloud.
enum GCloudErrorParser {
    static let authExpiredMessage = String(localized: "Термін дії входу gcloud минув — натисніть «Увійти».")

    private static let authExpiredMarkers = [
        "Reauthentication failed",
        "Reauthentication required",
        "There was a problem refreshing your current auth tokens",
        "invalid_grant",
        "invalid_rapt",
        "does not have any valid credentials",
        authExpiredMessage,
    ]

    /// Вивід gcloud (або вже перекладене повідомлення) означає, що потрібно увійти знову.
    static func isAuthExpired(_ text: String) -> Bool {
        authExpiredMarkers.contains { text.contains($0) }
    }

    static func message(from stderr: String, exitCode: Int32) -> String {
        if stderr.contains("no longer supported by gcloud") || stderr.contains("compatible version of Python") {
            return String(localized: "gcloud не запускається: потрібен Python 3.10+. Виконайте `~/google-cloud-sdk/install.sh --install-python true` або задайте CLOUDSDK_PYTHON.")
        }
        if stderr.contains("You do not currently have an active account selected") {
            return String(localized: "Немає активного акаунта gcloud — натисніть «Увійти».")
        }
        if isAuthExpired(stderr) {
            return authExpiredMessage
        }

        let lines = stderr
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let errorLines = lines.filter { $0.hasPrefix("ERROR:") }
        if !errorLines.isEmpty {
            return errorLines.map(stripErrorPrefix).joined(separator: "\n")
        }
        let tail = lines.suffix(3).joined(separator: "\n")
        if !tail.isEmpty {
            return tail
        }
        return String(localized: "gcloud завершився з кодом \(exitCode)")
    }

    /// `ERROR: (gcloud.compute.instances.list) Some text` → `Some text`.
    static func stripErrorPrefix(_ line: String) -> String {
        var text = line
        if text.hasPrefix("ERROR:") { text = String(text.dropFirst("ERROR:".count)).trimmingCharacters(in: .whitespaces) }
        if text.hasPrefix("("), let close = text.firstIndex(of: ")") {
            text = String(text[text.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        }
        return text
    }
}
