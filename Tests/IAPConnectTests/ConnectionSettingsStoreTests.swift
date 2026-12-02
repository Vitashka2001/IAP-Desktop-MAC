import Foundation
import Testing
@testable import IAPConnect

@MainActor
@Suite("Налаштування підключення по ВМ")
struct ConnectionSettingsStoreTests {
    private func tempFile() throws -> (JSONFileStore<ConnectionSettingsStore.FileContents>, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (JSONFileStore(url: dir.appendingPathComponent("connections.json")), dir)
    }

    @Test func savesPerInstanceAndPersists() throws {
        let (file, dir) = try tempFile()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try ConnectionSettingsStore(file: file)
        #expect(store.settings(project: "p", instance: "vm1") == ConnectionSettings())
        #expect(!store.hasCustomSettings(project: "p", instance: "vm1"))

        var s = ConnectionSettings()
        s.username = "admin"
        s.serverPort = 3390
        try store.save(s, project: "p", instance: "vm1")

        let reloaded = try ConnectionSettingsStore(file: file)
        #expect(reloaded.settings(project: "p", instance: "vm1") == s)
        #expect(reloaded.settings(project: "p", instance: "vm2") == ConnectionSettings())
        #expect(reloaded.settings(project: "other", instance: "vm1") == ConnectionSettings())

        try reloaded.remove(project: "p", instance: "vm1")
        #expect(try ConnectionSettingsStore(file: file).settings(project: "p", instance: "vm1") == ConnectionSettings())
    }

    @Test func fileNeverContainsPassword() throws {
        let (file, dir) = try tempFile()
        defer { try? FileManager.default.removeItem(at: dir) }

        var s = ConnectionSettings()
        s.username = "admin"
        try ConnectionSettingsStore(file: file).save(s, project: "p", instance: "vm")
        let text = try String(contentsOf: file.url, encoding: .utf8).lowercased()
        #expect(!text.contains("password"))

        let attributes = try FileManager.default.attributesOfItem(atPath: file.url.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
    }

    @Test func corruptFileThrows() throws {
        let (file, dir) = try tempFile()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("{ not json".utf8).write(to: file.url)
        #expect(throws: (any Error).self) { _ = try ConnectionSettingsStore(file: file) }
    }

    @Test func validation() {
        var s = ConnectionSettings()
        #expect(s.validationErrors.isEmpty)

        s.connectionTimeout = 1
        s.serverPort = 70000
        #expect(s.validationErrors.count == 2)

        s = ConnectionSettings()
        s.displayMode = .fixed
        s.desktopWidth = 100
        #expect(s.validationErrors.count == 1)

        s = ConnectionSettings()
        s.redirectDrive = true
        #expect(s.validationErrors.count == 1)
        s.drivePath = "/tmp"
        #expect(s.validationErrors.isEmpty)
    }
}

@Suite("Keychain", .serialized)
struct KeychainStoreTests {
    /// Окремий service, щоб не зачепити справжні записи програми.
    private let keychain = KeychainStore(service: "io.github.vitashka2001.iapconnect.tests.\(UUID().uuidString)")

    @Test func setReadUpdateDelete() throws {
        let account = KeychainStore.account(project: "p", instance: "vm", username: "admin")
        #expect(account == "p/vm/admin")
        defer { try? keychain.deletePassword(account: account) }

        #expect(try keychain.password(account: account) == nil)
        #expect(!keychain.hasPassword(account: account))

        try keychain.setPassword("s3cret-пароль", account: account, label: "IAP Connect test")
        #expect(keychain.hasPassword(account: account))
        #expect(try keychain.password(account: account) == "s3cret-пароль")

        try keychain.setPassword("new", account: account)
        #expect(try keychain.password(account: account) == "new")

        try keychain.deletePassword(account: account)
        #expect(!keychain.hasPassword(account: account))
        // Повторне видалення не є помилкою.
        try keychain.deletePassword(account: account)
    }
}
