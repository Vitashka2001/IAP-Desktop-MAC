import Foundation
import Testing
@testable import IAPConnect

@Suite("Налаштування та пошук gcloud")
struct SettingsTests {
    @Test func connectionSettingsToleratesMissingAndUnknownValues() throws {
        let json = #"{"username": "admin", "colorDepth": 24, "displayMode": "somethingNew"}"#
        let s = try JSONDecoder().decode(ConnectionSettings.self, from: Data(json.utf8))
        #expect(s.username == "admin")
        #expect(s.colorDepth == .bits24)
        #expect(s.displayMode == .fullScreen)
        #expect(s.serverPort == 3389)
        #expect(s.networkLevelAuthentication)
    }

    @Test func connectionSettingsRoundTrip() throws {
        var s = ConnectionSettings()
        s.username = "u"
        s.domain = "D"
        s.displayMode = .fixed
        s.backend = .freeRDP
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(ConnectionSettings.self, from: data) == s)
        #expect(!String(decoding: data, as: UTF8.self).lowercased().contains("password"))
    }

    @Test func jsonFileStoreRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = JSONFileStore<AppPreferences>(url: dir.appendingPathComponent("prefs.json"))
        #expect(try store.load() == nil)
        try store.save(AppPreferences(gcloudPath: "/x/gcloud", lastProjectID: "p"))
        #expect(try store.load() == AppPreferences(gcloudPath: "/x/gcloud", lastProjectID: "p"))
    }

    @Test func locatorAcceptsBinaryOrSDKDirectory() throws {
        let fm = FileManager.default
        let sdk = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("google-cloud-sdk")
        let bin = sdk.appendingPathComponent("bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: sdk.deletingLastPathComponent()) }

        let gcloud = bin.appendingPathComponent("gcloud")
        try Data("#!/bin/sh\n".utf8).write(to: gcloud)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gcloud.path)

        #expect(GCloudLocator.locate(customPath: gcloud.path) == .found(gcloud))
        #expect(GCloudLocator.locate(customPath: sdk.path) == .found(gcloud))
        #expect(GCloudLocator.locate(customPath: "/definitely/not/here") == .invalidCustomPath("/definitely/not/here"))
    }

    @Test func locatorChecksStandardLocations() {
        let paths = GCloudLocator.candidatePaths(home: "/Users/test")
        #expect(paths.prefix(3) == ["/opt/homebrew/bin/gcloud", "/usr/local/bin/gcloud", "/Users/test/google-cloud-sdk/bin/gcloud"])
    }

    @Test func processEnvironmentAddsCommonPaths() {
        let env = ProcessEnvironment.standard(base: ["PATH": "/usr/bin:/bin"])
        let path = env["PATH"] ?? ""
        #expect(path.hasPrefix("/opt/homebrew/bin:/usr/local/bin"))
        #expect(path.components(separatedBy: ":").filter { $0 == "/usr/bin" }.count == 1)
        #expect(env["CLOUDSDK_CORE_DISABLE_PROMPTS"] == "1")
    }

    @Test func processRunnerCapturesOutputAndTimeout() async throws {
        let ok = try await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo out; echo err >&2; exit 3"])
        #expect(ok.exitCode == 3)
        #expect(ok.stdoutText == "out\n")
        #expect(ok.stderr == "err\n")

        await #expect(throws: ProcessError.timedOut(seconds: 0)) {
            _ = try await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"], timeout: 0.3)
        }
    }
}
