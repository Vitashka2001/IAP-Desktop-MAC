import Foundation
import Testing
@testable import IAPConnect

/// Перевіряє життєвий цикл тунелю з фейковим gcloud (shell-скрипт замість справжнього CLI).
@MainActor
@Suite("IAPTunnel з фейковим gcloud", .serialized)
struct IAPTunnelIntegrationTests {
    private static func makeFakeGCloud(_ body: String) throws -> (GCloudClient, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fake-gcloud-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = dir.appendingPathComponent("gcloud")
        try Data(("#!/bin/sh\n" + body).utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return (GCloudClient(executable: script), dir)
    }

    private func makeTunnel(_ client: GCloudClient, timeout: TimeInterval = 10) throws -> IAPTunnel {
        let port = try #require(PortAllocator.findFree(startingAt: 33389))
        return IAPTunnel(
            key: InstanceKey(project: "demo", zone: "zone-a", name: "vm"),
            remotePort: 3389,
            localPort: port,
            connectTimeout: timeout,
            gcloud: client,
            log: EventLog(),
            portProvider: { _ in PortAllocator.findFree(startingAt: 33389) }
        )
    }

    @Test func becomesConnectedAndStops() async throws {
        // Імітуємо `start-iap-tunnel`: виводимо рядок готовності і справді слухаємо порт.
        let (client, dir) = try Self.makeFakeGCloud("""
        for arg in "$@"; do
          case "$arg" in --local-host-port=*) PORT="${arg##*:}";; esac
        done
        echo "Testing if tunnel connection works." >&2
        echo "Listening on port [$PORT]." >&2
        exec /usr/bin/nc -lk 127.0.0.1 "$PORT"
        """)
        defer { try? FileManager.default.removeItem(at: dir) }

        let tunnel = try makeTunnel(client)
        tunnel.start()
        #expect(tunnel.state == .connecting)
        try await tunnel.waitUntilReady()
        #expect(tunnel.state == .connected)
        #expect(tunnel.connectedAt != nil)
        let pid = try #require(tunnel.processIdentifier)

        tunnel.stop()
        #expect(tunnel.state == .stopped)
        for _ in 0..<40 where kill(pid, 0) == 0 {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(kill(pid, 0) != 0, "процес gcloud має завершитися")
    }

    @Test func terminateSynchronouslyKillsStubbornProcess() async throws {
        // Процес ігнорує SIGTERM — має бути вбитий SIGKILL після grace-періоду.
        let (client, dir) = try Self.makeFakeGCloud("""
        trap '' TERM
        for arg in "$@"; do
          case "$arg" in --local-host-port=*) PORT="${arg##*:}";; esac
        done
        echo "Listening on port [$PORT]." >&2
        while true; do sleep 1; done
        """)
        defer { try? FileManager.default.removeItem(at: dir) }

        let tunnel = try makeTunnel(client)
        tunnel.start()
        try await tunnel.waitUntilReady()
        let pid = try #require(tunnel.processIdentifier)

        tunnel.terminateSynchronously(grace: 0.3)
        try await Task.sleep(for: .milliseconds(200))
        #expect(kill(pid, 0) != 0, "процес має бути вбитий")
        #expect(tunnel.state == .stopped)
    }

    @Test func reportsGCloudError() async throws {
        let (client, dir) = try Self.makeFakeGCloud("""
        echo "ERROR: (gcloud.compute.start-iap-tunnel) Error while connecting [4033: 'not authorized']." >&2
        exit 1
        """)
        defer { try? FileManager.default.removeItem(at: dir) }

        let tunnel = try makeTunnel(client)
        tunnel.start()
        await #expect(throws: TunnelError.self) { try await tunnel.waitUntilReady() }
        #expect(tunnel.state == .failed("Error while connecting [4033: 'not authorized']."))
    }

    @Test func timesOutWhenNeverReady() async throws {
        let (client, dir) = try Self.makeFakeGCloud("exec /bin/sleep 30\n")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tunnel = try makeTunnel(client, timeout: 1)
        tunnel.start()
        await #expect(throws: TunnelError.self) { try await tunnel.waitUntilReady() }
        guard case .failed(let message) = tunnel.state else {
            Issue.record("очікувався стан failed, а маємо \(tunnel.state)")
            return
        }
        #expect(message.contains("не відкрився"))
    }
}
