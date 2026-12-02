import Foundation
import Testing
@testable import IAPConnect

@Suite("FreeRDP: аргументи та помилки")
struct FreeRDPTests {
    static var realFreeRDPTestsEnabled: Bool {
        ProcessInfo.processInfo.environment["IAPCONNECT_FREERDP_TESTS"] == "1"
            && FreeRDPLocator.locate(customPath: nil) != nil
    }

    private func args(_ s: ConnectionSettings, password: String? = nil) throws -> [String] {
        try FreeRDPArguments.build(host: "127.0.0.1", port: 13389, settings: s, password: password, title: "vm — IAP Connect")
    }

    @Test func credentialsAndAutologon() throws {
        var s = ConnectionSettings()
        s.username = "admin"
        s.domain = "CORP"
        let withPassword = try args(s, password: "p@ss word;1")
        #expect(withPassword.contains("/v:127.0.0.1:13389"))
        #expect(withPassword.contains("/u:admin"))
        #expect(withPassword.contains("/d:CORP"))
        #expect(withPassword.contains("/p:p@ss word;1"))

        s.automaticLogon = false
        #expect(!(try args(s, password: "x")).contains { $0.hasPrefix("/p:") })

        s.username = "CORP\\admin"
        #expect(!(try args(s)).contains { $0.hasPrefix("/d:") })
    }

    @Test func passwordIsRedactedForLog() throws {
        var s = ConnectionSettings()
        s.username = "admin"
        let redacted = FreeRDPArguments.redacted(try args(s, password: "secret"))
        #expect(redacted.contains("/p:********"))
        #expect(!redacted.joined().contains("secret"))
    }

    @Test func rejectsLineBreaksThatWouldInjectArguments() {
        var s = ConnectionSettings()
        s.username = "admin"
        #expect(throws: FreeRDPArguments.BuildError.lineBreakInValue("Пароль")) {
            _ = try args(s, password: "x\n/drive:all,/")
        }
    }

    @Test func settingsMapping() throws {
        var s = ConnectionSettings()
        s.displayMode = .fixed
        s.desktopWidth = 1600
        s.desktopHeight = 900
        s.colorDepth = .bits16
        s.audioPlayback = .remote
        s.redirectMicrophone = true
        s.redirectClipboard = false
        s.redirectDrive = true
        s.drivePath = "/Users/me/Shared Files"
        s.redirectPrinters = true
        s.windowsShortcuts = .always
        s.networkLevelAuthentication = false
        s.autoReconnectTunnel = false
        let a = try args(s)
        #expect(a.contains("/size:1600x900"))
        #expect(!a.contains("/f"))
        #expect(a.contains("/bpp:16"))
        #expect(a.contains("/audio-mode:1"))
        #expect(a.contains("/microphone"))
        #expect(a.contains("-clipboard"))
        #expect(a.contains("/drive:IAPConnect,/Users/me/Shared Files"))
        #expect(a.contains("/printer"))
        #expect(a.contains("+grab-keyboard"))
        #expect(a.contains("/sec:nla:off"))
        #expect(!a.contains("+auto-reconnect"))

        let defaults = try args(ConnectionSettings())
        #expect(defaults.contains("/f"))
        #expect(defaults.contains("/sound"))
        #expect(defaults.contains("+clipboard"))
        #expect(defaults.contains("+auto-reconnect"))
        #expect(defaults.contains("/cert:ignore"))
        #expect(!defaults.contains { $0.hasPrefix("/sec:") })
    }

    @Test func stdinPayloadIsOneArgumentPerLine() {
        let payload = String(decoding: FreeRDPArguments.stdinPayload(["/v:a", "/u:b"]), as: UTF8.self)
        #expect(payload == "/v:a\n/u:b\n")
    }

    @Test func errorDescriptions() {
        #expect(FreeRDPErrorParser.describe(exitCode: 0, stderr: "") == nil)
        #expect(FreeRDPErrorParser.describe(exitCode: 11, stderr: "") == nil)
        #expect(FreeRDPErrorParser.describe(exitCode: 132, stderr: "[ERROR] ERRCONNECT_LOGON_FAILURE [0x00020014]")?
            .contains("невірне ім'я користувача або пароль") == true)
        #expect(FreeRDPErrorParser.describe(exitCode: 5, stderr: "[ERROR][com.freerdp] - [fn]: something broke") == "something broke (код 5)")
        #expect(FreeRDPErrorParser.describe(exitCode: 7, stderr: "") == "FreeRDP завершився з кодом 7")
    }

    /// Справжній sdl-freerdp має прийняти всі згенеровані аргументи й дійти до з'єднання
    /// (порт 1 закритий → ERRCONNECT_CONNECT_FAILED). Невідомий аргумент дав би помилку розбору.
    @Test(.enabled(if: FreeRDPTests.realFreeRDPTestsEnabled, "потрібні IAPCONNECT_FREERDP_TESTS=1 і встановлений FreeRDP"))
    func realFreeRDPAcceptsGeneratedArguments() async throws {
        // Повільний тест (близько 20 с), тому вмикається явно через make test-freerdp.
        let executable = try #require(FreeRDPLocator.locate(customPath: nil))

        var variants: [ConnectionSettings] = []
        var a = ConnectionSettings()
        a.username = "admin"
        a.domain = "CORP"
        variants.append(a)

        var b = a
        b.displayMode = .fixed
        b.colorDepth = .bits24
        b.audioPlayback = .off
        b.redirectMicrophone = true
        b.redirectClipboard = false
        b.redirectDrive = true
        b.drivePath = FileManager.default.temporaryDirectory.path
        b.redirectPrinters = true
        b.windowsShortcuts = .never
        b.networkLevelAuthentication = false
        b.autoReconnectTunnel = false
        b.connectionBar = .autoHide
        variants.append(b)

        var c = a
        c.displayMode = .fitWindow
        c.audioPlayback = .remote
        c.windowsShortcuts = .always
        variants.append(c)

        let payloads = try variants.map { settings in
            FreeRDPArguments.stdinPayload(try FreeRDPArguments.build(
                host: "127.0.0.1", port: 1, settings: settings, password: "secret", title: "test"
            ))
        }
        // Варіанти запускаються паралельно: кожен FreeRDP чекає таймауту з'єднання ~15 с.
        async let first = runFreeRDP(executable, payload: payloads[0])
        async let second = runFreeRDP(executable, payload: payloads[1])
        async let third = runFreeRDP(executable, payload: payloads[2])
        let results = try await [first, second, third]

        for result in results {
            #expect(result.output.contains("ERRCONNECT_CONNECT_FAILED"), "код \(result.code): \(result.output.suffix(400))")
            #expect(!result.output.contains("secret"))
        }
    }

    private func runFreeRDP(_ executable: URL, payload: Data) async throws -> (code: Int32, output: String) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = executable
                process.arguments = ["/args-from:stdin"]
                let input = Pipe(), output = Pipe()
                process.standardInput = input
                process.standardOutput = output
                process.standardError = output
                do {
                    try process.run()
                    try input.fileHandleForWriting.write(contentsOf: payload)
                    try input.fileHandleForWriting.close()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
                    if process.isRunning { process.terminate() }
                }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }
}
