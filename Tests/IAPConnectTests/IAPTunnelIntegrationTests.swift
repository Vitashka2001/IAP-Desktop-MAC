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

    private func makeTunnel(
        _ client: GCloudClient,
        timeout: TimeInterval = 10,
        autoReconnect: Bool = true,
        policy: ReconnectPolicy = .default
    ) throws -> IAPTunnel {
        let port = try #require(PortAllocator.findFree(startingAt: 33389))
        return IAPTunnel(
            key: InstanceKey(project: "demo", zone: "zone-a", name: "vm"),
            remotePort: 3389,
            localPort: port,
            connectTimeout: timeout,
            autoReconnect: autoReconnect,
            reconnectPolicy: policy,
            gcloud: client,
            log: EventLog(),
            portProvider: { _ in PortAllocator.findFree(startingAt: 33389) }
        )
    }

    /// Скрипт: запуск №N пишеться в лічильник; поведінка задається shell-фрагментом з $RUN.
    private static func countingScript(_ behaviour: String) -> String {
        """
        DIR="$(cd "$(dirname "$0")" && pwd)"
        RUN=$(( $(cat "$DIR/runs" 2>/dev/null || echo 0) + 1 ))
        echo "$RUN" > "$DIR/runs"
        for arg in "$@"; do
          case "$arg" in --local-host-port=*) PORT="${arg##*:}";; esac
        done
        \(behaviour)
        """
    }

    private func waitFor(_ timeout: Duration = .seconds(15), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else { return }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    @Test func reconnectsAfterDrop() async throws {
        // Перший запуск слухає 1 с і падає, наступні — працюють.
        let (client, dir) = try Self.makeFakeGCloud(Self.countingScript("""
        echo "Listening on port [$PORT]." >&2
        if [ "$RUN" -eq 1 ]; then
          /usr/bin/nc -l 127.0.0.1 "$PORT" & NC=$!; sleep 1; kill $NC
          echo "ERROR: (gcloud.compute.start-iap-tunnel) Connection lost." >&2
          exit 1
        fi
        exec /usr/bin/nc -lk 127.0.0.1 "$PORT"
        """))
        defer { try? FileManager.default.removeItem(at: dir) }

        let tunnel = try makeTunnel(client, policy: ReconnectPolicy(delays: [1], maxConsecutiveAttempts: 3))
        tunnel.start()
        try await tunnel.waitUntilReady()
        let port = tunnel.localPort

        try await waitFor { if case .reconnecting = tunnel.state { return true }; return false }
        guard case .reconnecting(let attempt, _) = tunnel.state else {
            Issue.record("очікувалось перепідключення, а стан \(tunnel.state)")
            return
        }
        #expect(attempt == 1)

        try await waitFor { tunnel.state == .connected }
        #expect(tunnel.state == .connected)
        #expect(tunnel.reconnectCount == 1)
        #expect(tunnel.localPort == port, "після перепідключення порт має лишитися тим самим")
        tunnel.stop()
    }

    @Test func noReconnectWhenDisabled() async throws {
        let (client, dir) = try Self.makeFakeGCloud(Self.countingScript("""
        echo "Listening on port [$PORT]." >&2
        /usr/bin/nc -l 127.0.0.1 "$PORT" & NC=$!; sleep 1; kill $NC
        exit 1
        """))
        defer { try? FileManager.default.removeItem(at: dir) }

        let tunnel = try makeTunnel(client, autoReconnect: false)
        tunnel.start()
        try await tunnel.waitUntilReady()
        try await waitFor { if case .failed = tunnel.state { return true }; return false }
        guard case .failed(let message) = tunnel.state else {
            Issue.record("очікувався стан failed, а маємо \(tunnel.state)")
            return
        }
        #expect(message.contains("неочікувано"))
        #expect(tunnel.reconnectCount == 0)
    }

    @Test func givesUpAfterMaxAttempts() async throws {
        // Перший запуск підключається і падає, усі наступні одразу завершуються з помилкою.
        let (client, dir) = try Self.makeFakeGCloud(Self.countingScript("""
        if [ "$RUN" -eq 1 ]; then
          echo "Listening on port [$PORT]." >&2
          /usr/bin/nc -l 127.0.0.1 "$PORT" & NC=$!; sleep 1; kill $NC
          exit 1
        fi
        echo "ERROR: (gcloud.compute.start-iap-tunnel) Error while connecting [4003: 'failed to connect to backend']." >&2
        exit 1
        """))
        defer { try? FileManager.default.removeItem(at: dir) }

        let tunnel = try makeTunnel(client, policy: ReconnectPolicy(delays: [1], maxConsecutiveAttempts: 2))
        tunnel.start()
        try await tunnel.waitUntilReady()
        try await waitFor(.seconds(20)) { if case .failed = tunnel.state { return true }; return false }
        guard case .failed(let message) = tunnel.state else {
            Issue.record("очікувався стан failed, а маємо \(tunnel.state)")
            return
        }
        #expect(message.contains("після 2 спроб"))
        #expect(message.contains("4003"))
        #expect(tunnel.reconnectCount == 2)
    }

    @Test func stopCancelsPendingReconnect() async throws {
        let (client, dir) = try Self.makeFakeGCloud(Self.countingScript("""
        echo "Listening on port [$PORT]." >&2
        /usr/bin/nc -l 127.0.0.1 "$PORT" & NC=$!; sleep 1; kill $NC
        exit 1
        """))
        defer { try? FileManager.default.removeItem(at: dir) }

        let tunnel = try makeTunnel(client, policy: ReconnectPolicy(delays: [5], maxConsecutiveAttempts: 3))
        tunnel.start()
        try await tunnel.waitUntilReady()
        try await waitFor { if case .reconnecting = tunnel.state { return true }; return false }
        tunnel.stop()
        try await Task.sleep(for: .seconds(6))
        #expect(tunnel.state == .stopped)
        #expect(tunnel.reconnectCount == 0)
        let runs = try String(contentsOf: dir.appendingPathComponent("runs"), encoding: .utf8)
        #expect(runs.trimmingCharacters(in: .whitespacesAndNewlines) == "1")
    }

    @Test func reconnectPolicyDelays() {
        let policy = ReconnectPolicy.default
        #expect([1, 2, 3, 4, 5, 30].map(policy.delay(forAttempt:)) == [1, 2, 5, 10, 10, 10])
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
