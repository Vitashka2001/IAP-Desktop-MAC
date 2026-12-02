import Foundation
import Testing
@testable import IAPConnect

@Suite("Осиротілі тунелі")
struct OrphanTunnelsTests {
    @Test func findsOnlyOrphanedTunnelsCreatedByApp() {
        let ps = """
          501     1 /Users/me/.config/gcloud/virtenv/bin/python3 /Users/me/google-cloud-sdk/lib/gcloud.py compute start-iap-tunnel win-server-01 3389 --local-host-port=127.0.0.1:13389 --zone europe-west3-c --project demo
          502   777 /Users/me/.config/gcloud/virtenv/bin/python3 /Users/me/google-cloud-sdk/lib/gcloud.py compute start-iap-tunnel other-vm 3389 --local-host-port=127.0.0.1:13390 --zone z --project demo
          503     1 /Users/me/.config/gcloud/virtenv/bin/python3 /Users/me/google-cloud-sdk/lib/gcloud.py compute start-iap-tunnel manual 22 --local-host-port=localhost:2222 --zone z --project demo
          504     1 /usr/sbin/cfprefsd agent
        """
        let orphans = OrphanTunnels.parse(psOutput: ps)
        #expect(orphans == [OrphanTunnels.Entry(pid: 501, port: 13389, instance: "win-server-01")])
    }

    @Test func ignoresGarbage() {
        #expect(OrphanTunnels.parse(psOutput: "").isEmpty)
        #expect(OrphanTunnels.parse(psOutput: "abc def\n  12\n").isEmpty)
    }
}

@Suite("Файл журналу")
struct LogFileTests {
    @Test func appendsAndRotates() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("iapconnect.log")

        let writer = LogFileWriter(url: url, maxBytes: 200)
        writer.append("перший рядок")
        writer.append("другий рядок")
        writer.flush()
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text == "перший рядок\nдругий рядок\n")
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)

        for i in 0..<20 { writer.append("рядок номер \(i) для ротації") }
        writer.flush()
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("1").path))
    }

    @MainActor
    @Test func eventLogWritesFormattedLines() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("events.log")

        let log = EventLog(maxEntries: 3, fileURL: url)
        log.info("старт")
        log.error("помилка")
        log.add(.gcloud, "сирий вивід")
        log.warning("увага")
        #expect(log.entries.count == 3, "у пам'яті тримається не більше maxEntries")
        #expect(log.plainText(levels: [.error]).hasSuffix("[error] помилка"))

        // Дочекатися фонового запису: новий writer на тій самій черзі не підходить, тож трохи чекаємо.
        var text = ""
        for _ in 0..<50 {
            text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            if text.contains("увага") { break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        let lines = text.split(separator: "\n")
        #expect(lines.count == 4, "у файл пишуться всі записи")
        #expect(lines.first?.contains("[info] старт") == true)
        #expect(lines.first?.range(of: #"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} "#, options: .regularExpression) != nil)
    }
}
