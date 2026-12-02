import Foundation
import Observation

/// Реєстр тунелів: по одному на ВМ, кілька ВМ одночасно.
@MainActor
@Observable
final class TunnelManager {
    private(set) var tunnels: [InstanceKey: IAPTunnel] = [:]

    @ObservationIgnored private let log: EventLog
    /// Вивід тунелю свідчить про прострочений вхід gcloud.
    @ObservationIgnored var onAuthProblem: (@MainActor (String) -> Void)?

    init(log: EventLog) {
        self.log = log
    }

    func tunnel(for key: InstanceKey) -> IAPTunnel? {
        tunnels[key]
    }

    var activeTunnels: [IAPTunnel] {
        tunnels.values.filter { $0.state.isActive }.sorted { $0.key.name < $1.key.name }
    }

    /// Повертає активний тунель або створює й запускає новий.
    @discardableResult
    func open(key: InstanceKey, gcloud: GCloudClient, settings: ConnectionSettings) throws -> IAPTunnel {
        if let existing = tunnels[key], existing.state.isActive, existing.remotePort == settings.serverPort {
            return existing
        }
        let previousPort = tunnels[key]?.localPort
        tunnels[key]?.stop()

        guard let port = reservePort(preferred: previousPort, for: key) else {
            throw TunnelError.noFreePort
        }

        let tunnel = IAPTunnel(
            key: key,
            remotePort: settings.serverPort,
            localPort: port,
            connectTimeout: TimeInterval(max(5, settings.connectionTimeout)),
            autoReconnect: settings.autoReconnectTunnel,
            gcloud: gcloud,
            log: log,
            onAuthProblem: { [weak self] message in self?.onAuthProblem?(message) },
            portProvider: { [weak self] preferred in
                self?.reservePort(preferred: preferred, for: key)
            }
        )
        tunnels[key] = tunnel
        tunnel.start()
        return tunnel
    }

    func close(_ key: InstanceKey) {
        tunnels[key]?.stop()
    }

    /// Для виходу з програми: синхронно вбиває всі процеси gcloud.
    func terminateAll() {
        let running = tunnels.values.filter { $0.processIdentifier != nil }
        guard !running.isEmpty else { return }
        log.info(String(localized: "Закриваю тунелі: \(running.count)"))
        for tunnel in running {
            tunnel.terminateSynchronously()
        }
    }

    /// Вільний порт від 13389, не зайнятий іншими нашими тунелями.
    private func reservePort(preferred: UInt16?, for key: InstanceKey) -> UInt16? {
        let used = Set(tunnels.filter { $0.key != key && $0.value.state.isActive }.map { $0.value.localPort })
        if let preferred, !used.contains(preferred), PortAllocator.isFree(preferred) {
            return preferred
        }
        return PortAllocator.findFree(startingAt: PortAllocator.defaultStartPort, excluding: used)
    }
}
