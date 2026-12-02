import Foundation
import Testing
@testable import IAPConnect

@Suite("Сесії FreeRDP: як завершилися")
@MainActor
struct FreeRDPSessionOutcomeTests {
    private let key = InstanceKey(project: "demo", zone: "z", name: "vm")

    /// Фейковий FreeRDP: читає stdin, друкує `stderrText` і завершується з кодом `exitCode`
    /// (або чекає, поки його не вб'ють, якщо `exitCode == nil`).
    private func fakeFreeRDP(stderrText: String = "", exitCode: Int32?) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = dir.appendingPathComponent("sdl-freerdp")
        let tail = exitCode.map { "exit \($0)" } ?? "sleep 30"
        try """
        #!/bin/sh
        cat > /dev/null
        printf '%s\\n' '\(stderrText)' >&2
        \(tail)
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }

    private func run(_ executable: URL, terminate: Bool = false) async throws -> FreeRDPOutcome? {
        let sessions = FreeRDPSessions(log: EventLog(maxEntries: 100, fileURL: nil))
        var outcome: FreeRDPOutcome?
        sessions.onSessionEnded = { endedKey, result in
            #expect(endedKey == key)
            outcome = result
        }
        try sessions.launch(executable: executable, arguments: ["/v:127.0.0.1:1", "/p:secret"], instance: key)
        #expect(sessions.count(for: key) == 1)
        if terminate {
            try await Task.sleep(for: .milliseconds(200))
            sessions.terminate(for: key)
        }
        for _ in 0..<50 where outcome == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(sessions.count(for: key) == 0)
        return outcome
    }

    @Test func userClosedWindow() async throws {
        #expect(try await run(fakeFreeRDP(exitCode: 0)) == .normal)
    }

    @Test func wrongPasswordIsRecognised() async throws {
        let outcome = try await run(fakeFreeRDP(stderrText: "[ERROR] ERRCONNECT_LOGON_FAILURE [0x00020014]", exitCode: 132))
        guard case .authenticationFailed = outcome else {
            Issue.record("очікувалась помилка автентифікації, отримано \(String(describing: outcome))")
            return
        }
    }

    @Test func otherErrorsAreFailures() async throws {
        let outcome = try await run(fakeFreeRDP(stderrText: "[ERROR] ERRCONNECT_CONNECT_FAILED", exitCode: 141))
        guard case .failed = outcome else {
            Issue.record("очікувалась помилка, отримано \(String(describing: outcome))")
            return
        }
    }

    @Test func closedByApp() async throws {
        #expect(try await run(fakeFreeRDP(exitCode: nil), terminate: true) == .closedByApp)
    }

    @Test func authenticationFailureDetection() {
        #expect(FreeRDPErrorParser.isAuthenticationFailure("x ERRCONNECT_LOGON_FAILURE y"))
        #expect(FreeRDPErrorParser.isAuthenticationFailure("ERRCONNECT_WRONG_PASSWORD"))
        #expect(!FreeRDPErrorParser.isAuthenticationFailure("ERRCONNECT_CONNECT_FAILED"))
        #expect(!FreeRDPErrorParser.isAuthenticationFailure(""))
    }
}

@Suite("FreeRDP: вікно підключення та вхід gcloud")
struct ConnectionDialogAndReauthTests {
    @Test func sdlConnectionDialogDisabledOnlyForSDL() throws {
        let sdl = try FreeRDPArguments.build(host: "127.0.0.1", port: 1, settings: ConnectionSettings(), password: nil, title: "t")
        #expect(sdl.contains("-sdl-connection-dialog"))
        let x = try FreeRDPArguments.build(host: "127.0.0.1", port: 1, settings: ConnectionSettings(), password: nil, title: "t", sdlClient: false)
        #expect(!x.contains("-sdl-connection-dialog"))
    }

    @Test func detectsExpiredGCloudLogin() {
        #expect(GCloudErrorParser.isAuthExpired("ERROR: (gcloud.compute.instances.list) There was a problem refreshing your current auth tokens: Reauthentication failed."))
        #expect(GCloudErrorParser.isAuthExpired("google.auth.exceptions.RefreshError: ('invalid_grant: Bad Request')"))
        #expect(GCloudErrorParser.message(from: "Reauthentication required.", exitCode: 1) == GCloudErrorParser.authExpiredMessage)
        #expect(GCloudErrorParser.isAuthExpired(GCloudErrorParser.authExpiredMessage))
        #expect(!GCloudErrorParser.isAuthExpired("ERROR: (gcloud.compute.instances.list) Some requests did not succeed: permission denied"))
        #expect(GCloudErrorParser.isAuthExpired("ERROR: (gcloud.auth.print-access-token) Your current active account [a@example.com] does not have any valid credentials"))
    }

    /// Фонова перевірка входу: токен не виводиться (`--format=none`), прострочений вхід розпізнається.
    @Test func checkAuthUsesSilentTokenRefresh() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iapconnect-auth-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("gcloud")
        let flag = dir.appendingPathComponent("expired")
        try """
        #!/bin/sh
        [ "$*" = "auth print-access-token --format=none" ] || { echo "unexpected: $*" >&2; exit 2; }
        if [ -f "\(flag.path)" ]; then
          echo "ERROR: (gcloud.auth.print-access-token) There was a problem refreshing your current auth tokens: Reauthentication failed." >&2
          exit 1
        fi
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let client = GCloudClient(executable: script)
        try await client.checkAuth()

        FileManager.default.createFile(atPath: flag.path, contents: nil)
        do {
            try await client.checkAuth()
            Issue.record("checkAuth мав завершитися помилкою")
        } catch {
            #expect(GCloudErrorParser.isAuthExpired(error.localizedDescription))
        }
    }
}
