import Foundation
import Observation
import Testing
@testable import IAPConnect

@Suite("Встановлення програм")
struct SetupTests {
    // MARK: - Homebrew

    @Test func brewNeverAsksQuestions() {
        let env = Homebrew.environment(base: ["PATH": "/usr/bin"])
        #expect(env["PATH"] == "/usr/bin")
        #expect(env["NONINTERACTIVE"] == "1")
        #expect(env["HOMEBREW_NO_ASK"] == "1")
        #expect(SetupComponent.gcloud.command == "brew install --cask gcloud-cli")
        #expect(SetupComponent.freeRDP.command == FreeRDPLocator.installHint)
    }

    @Test func packageSignatureMustBeHomebrews() {
        let good = """
        Package "Homebrew.pkg":
           Status: signed by a developer certificate issued by Apple for distribution
           Certificate Chain:
            1. Developer ID Installer: Example Person (927JGANW46)
            2. Developer ID Certification Authority
        """
        #expect(Homebrew.isTrustedSignature(exitCode: 0, output: good))
        #expect(!Homebrew.isTrustedSignature(exitCode: 1, output: good))
        #expect(!Homebrew.isTrustedSignature(exitCode: 0, output: good.replacingOccurrences(of: "927JGANW46", with: "ABCDE12345")))
        // Team ID деінде (наприклад, у назві файлу) не рахується.
        #expect(!Homebrew.isTrustedSignature(exitCode: 0, output: "Package \"(927JGANW46)\":\n   Status: no signature"))
    }

    @Test func failureMessages() {
        #expect(Homebrew.failureMessage(output: ["==> Fetching", "Error: No available formula", "tail"], exitCode: 1) == "No available formula")
        #expect(Homebrew.failureMessage(output: ["a", "  last  "], exitCode: 1) == "last")
        #expect(Homebrew.failureMessage(output: [], exitCode: 7).contains("7"))
        let offline = Homebrew.failureMessage(output: ["curl: (6) Could not resolve host: ghcr.io", "Error: Download failed"], exitCode: 1)
        #expect(!offline.contains("Download failed"))
    }

    @Test func locatesOnlyExistingBrew() throws {
        let brew = try FakeBrew(script: "exit 0")
        #expect(Homebrew.locate(candidates: ["/nonexistent/brew", brew.url.path])?.path == brew.url.path)
        #expect(Homebrew.locate(candidates: ["/nonexistent/brew"]) == nil)
    }

    // MARK: - Потокове читання

    @Test func splitsLinesAcrossChunks() {
        var splitter = LineSplitter()
        #expect(splitter.append(Data("one\ntw".utf8)) == ["one"])
        #expect(splitter.append(Data("o\r50%\r\n\nthr".utf8)) == ["two", "50%"])
        #expect(splitter.finish() == ["thr"])
        #expect(splitter.finish().isEmpty)
        // Кирилиця, розрізана посеред символу.
        let bytes = Data("Привіт\n".utf8)
        #expect(splitter.append(bytes.prefix(3)).isEmpty)
        #expect(splitter.append(bytes.dropFirst(3)) == ["Привіт"])
    }

    // MARK: - Черга

    @Test @MainActor func installsEverythingInOrder() async throws {
        let brew = try FakeBrew(script: #"""
        echo "==> $*"; [ -n "$HOMEBREW_NO_ASK" ] || exit 9
        if read -r _; then exit 8; fi
        case "$*" in *gcloud-cli*) touch "$DIR/gcloud";; *freerdp*) touch "$DIR/freeRDP";; esac
        """#)
        let harness = Harness(brew: brew)
        harness.installer.install([.gcloud, .freeRDP])
        #expect(harness.installer.isQueued(.freeRDP))
        await harness.wait()
        #expect(harness.installer.phase == .idle)
        #expect(harness.installed == [.gcloud, .freeRDP])
        #expect(harness.installer.output == ["==> install freerdp"])
    }

    /// Представлення мають дізнатися і про початок, і про кінець роботи.
    @Test @MainActor func busyStateIsObservable() async throws {
        let harness = Harness(brew: try FakeBrew(script: #"touch "$DIR/freeRDP""#))
        let changes = Counter()
        func track() {
            withObservationTracking { _ = harness.installer.isBusy } onChange: { changes.increment() }
        }
        track()
        harness.installer.install([.freeRDP])
        #expect(changes.value == 1)
        track()
        await harness.wait()
        #expect(!harness.installer.isBusy)
        #expect(changes.value == 2)
    }

    @Test @MainActor func skipsInstalledAndDuplicates() async throws {
        let brew = try FakeBrew(script: #"echo x >> "$DIR/calls"; sleep 0.3; touch "$DIR/freeRDP""#)
        try brew.touch("gcloud")
        let harness = Harness(brew: brew)
        harness.installer.install([.gcloud, .freeRDP])
        harness.installer.install([.freeRDP])
        #expect(harness.installer.queue == [.freeRDP])
        await harness.wait()
        #expect(harness.installed == [.freeRDP])
        #expect(try String(contentsOf: brew.folder.appendingPathComponent("calls"), encoding: .utf8) == "x\n")
    }

    @Test @MainActor func failureStopsAndRetryContinues() async throws {
        let brew = try FakeBrew(script: #"""
        case "$*" in *gcloud-cli*) touch "$DIR/gcloud"; exit 0;; esac
        if [ -f "$DIR/fixed" ]; then touch "$DIR/freeRDP"; else echo "Error: Boom" >&2; exit 1; fi
        """#)
        let harness = Harness(brew: brew)
        harness.installer.install([.gcloud, .freeRDP])
        await harness.wait()
        #expect(harness.installer.phase == .failed(.freeRDP, "Boom"))
        #expect(harness.installed == [.gcloud])

        try brew.touch("fixed")
        harness.installer.retry()
        await harness.wait()
        #expect(harness.installer.phase == .idle)
        #expect(harness.installed == [.gcloud, .freeRDP])
    }

    @Test @MainActor func successWithoutBinaryIsAnError() async throws {
        let harness = Harness(brew: try FakeBrew(script: "exit 0"))
        harness.installer.install([.freeRDP])
        await harness.wait()
        guard case .failed(.freeRDP, _) = harness.installer.phase else {
            Issue.record("Очікувалася помилка, а не \(harness.installer.phase)")
            return
        }
        harness.installer.dismissError()
        #expect(harness.installer.phase == .idle)
    }

    @Test @MainActor func cancelStopsChildProcessesToo() async throws {
        let brew = try FakeBrew(script: #"""
        /bin/sleep 60 & echo $! > "$DIR/child"
        echo started
        wait
        """#)
        let harness = Harness(brew: brew)
        harness.installer.install([.freeRDP])
        for _ in 0..<100 where harness.installer.output.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(harness.installer.output == ["started"])
        let child = try #require(pid_t(try String(contentsOf: brew.folder.appendingPathComponent("child"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)))

        let start = Date()
        harness.installer.cancel()
        await harness.wait()
        #expect(Date().timeIntervalSince(start) < 9)
        #expect(harness.installer.phase == .idle)
        #expect(harness.installed.isEmpty)
        try await Task.sleep(for: .milliseconds(200))
        #expect(kill(child, 0) != 0, "нащадок brew ще живий")
    }

    @Test @MainActor func withoutHomebrewAndAdminRightsExplains() async throws {
        let harness = Harness(brew: nil, administrator: false)
        harness.installer.install([.gcloud])
        await harness.wait()
        #expect(harness.installer.phase == .failed(.gcloud, HomebrewSetup.SetupError.notAdministrator.localizedDescription))
    }

    // MARK: - Нові користувачі й типовий клієнт

    @Test func onboardingOnlyForNewUsers() {
        #expect(AppPreferences().needsOnboarding(hasSavedConnections: false))
        #expect(!AppPreferences().needsOnboarding(hasSavedConnections: true))
        #expect(!AppPreferences(lastProjectID: "p").needsOnboarding(hasSavedConnections: false))
        // Прапорець важливіший: проєкт обрано, але кроки ще не завершено.
        #expect(AppPreferences(lastProjectID: "p", onboardingFinished: false).needsOnboarding(hasSavedConnections: true))
        #expect(!AppPreferences(onboardingFinished: true).needsOnboarding(hasSavedConnections: false))
    }

    @Test func oldPreferencesStillDecode() throws {
        let old = try JSONDecoder().decode(AppPreferences.self, from: Data(#"{"lastProjectID":"p"}"#.utf8))
        #expect(old.onboardingFinished == nil)
        #expect(old.lastProjectID == "p")
    }

    @Test func freeRDPIsPreferred() {
        typealias Backend = ConnectionSettings.Backend
        #expect(Backend.preferred(freeRDPInstalled: true, windowsAppInstalled: true) == .freeRDP)
        #expect(Backend.preferred(freeRDPInstalled: false, windowsAppInstalled: true) == .windowsApp)
        #expect(Backend.preferred(freeRDPInstalled: false, windowsAppInstalled: false) == .freeRDP)
    }

    @Test @MainActor func fallbackDoesNotOverrideSavedSettings() throws {
        let store = ConnectionSettingsStore()
        var fallback = ConnectionSettings()
        fallback.backend = .freeRDP
        try store.save(ConnectionSettings(), project: "p", instance: "saved")
        #expect(store.settings(project: "p", instance: "saved", default: fallback).backend == .windowsApp)
        #expect(store.settings(project: "p", instance: "new", default: fallback).backend == .freeRDP)
    }

    @Test func inMemoryKeychain() throws {
        let store = KeychainStore.inMemory()
        try store.setPassword("x", account: "a")
        #expect(store.hasPassword(account: "a"))
        #expect(try store.password(account: "a") == "x")
        #expect(!KeychainStore.inMemory().hasPassword(account: "a"))
        try store.deletePassword(account: "a")
        #expect(!store.hasPassword(account: "a"))
    }
}

/// Скрипт замість brew; `$DIR` — його тека, файли в ній позначають «встановлені» програми.
private struct FakeBrew {
    let folder: URL
    var url: URL { folder.appendingPathComponent("brew") }

    init(script: String) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fake-brew-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("#!/bin/bash\nDIR='\(folder.path)'\n\(script)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    func touch(_ name: String) throws {
        try Data().write(to: folder.appendingPathComponent(name))
    }

    func has(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

@MainActor
private final class Harness {
    let installer: SetupInstaller
    private(set) var installed: [SetupComponent] = []

    init(brew: FakeBrew?, administrator: Bool = true) {
        installer = SetupInstaller(log: EventLog(), actions: .init(isInstalled: { _ in false }, didInstall: { _ in }))
        installer.actions = .init(
            locateBrew: { brew?.url },
            canInstallHomebrew: { administrator },
            isInstalled: { brew?.has($0.rawValue) ?? false },
            didInstall: { [weak self] in self?.installed.append($0) }
        )
    }

    func wait() async {
        for _ in 0..<400 where installer.isBusy { try? await Task.sleep(for: .milliseconds(50)) }
    }
}
