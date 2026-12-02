import AppKit
import SwiftUI

struct InstanceDetailView: View {
    @Environment(AppState.self) private var state
    let instance: ComputeInstance

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 16)

            TabView {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        TunnelPanel(instance: instance, tunnel: state.tunnel(for: instance))
                        instanceInfo
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .tabItem { Text("Огляд") }

                ConnectionSettingsView(instance: instance)
                    .tabItem { Text("Налаштування підключення") }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: instance.isWindows ? "pc" : "server.rack")
                .font(.title)
                .foregroundStyle(.secondary)
            Text(instance.name)
                .font(.title.bold())
                .textSelection(.enabled)
            StatusBadge(text: instance.rawStatus, color: instance.status.color)
            Spacer()
        }
    }

    private var instanceInfo: some View {
        GroupBox("Віртуальна машина") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                InfoRow(label: "Проєкт", value: state.selectedProjectID)
                InfoRow(label: "Зона", value: instance.zone)
                InfoRow(label: "ОС", value: instance.osDescription)
                InfoRow(label: "Тип машини", value: instance.machineType ?? "—")
                InfoRow(label: "Внутрішня IP", value: instance.internalIP ?? "—")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
    }
}

struct TunnelPanel: View {
    @Environment(AppState.self) private var state
    let instance: ComputeInstance
    let tunnel: IAPTunnel?

    private var tunnelState: TunnelState { tunnel?.state ?? .stopped }

    var body: some View {
        GroupBox("IAP-тунель") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    if tunnelState.isPending {
                        ProgressView().controlSize(.small)
                    } else {
                        Circle().fill(tunnelState.color).frame(width: 10, height: 10)
                    }
                    Text(tunnelState.title).font(.headline)
                    Spacer()
                }

                if case .failed(let message) = tunnelState {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                let settings = state.connectionSettings(for: instance)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    InfoRow(label: "RDP-клієнт", value: settings.backend.title)
                    InfoRow(
                        label: "Користувач",
                        value: settings.qualifiedUsername.isEmpty ? "не задано (буде запит при вході)" : settings.qualifiedUsername
                    )
                    InfoRow(label: "Локальний порт", value: tunnel.map { "127.0.0.1:\($0.localPort)" } ?? "—")
                    InfoRow(label: "Порт сервера", value: String(tunnel?.remotePort ?? settings.serverPort))
                    InfoRow(label: "Перепідключень", value: String(tunnel?.reconnectCount ?? 0))
                    let freeRDPCount = state.freeRDPSessions.count(for: instance.key(project: state.selectedProjectID))
                    if freeRDPCount > 0 {
                        InfoRow(label: "Сесій FreeRDP", value: String(freeRDPCount))
                    }
                    if let connectedAt = tunnel?.connectedAt {
                        InfoRow(label: "Підключено о", value: connectedAt.formatted(date: .omitted, time: .standard))
                    }
                }

                HStack {
                    Button {
                        Task { await state.openRDP(for: instance) }
                    } label: {
                        Label("Відкрити RDP", systemImage: "play.display")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(tunnelState.isPending)

                    if tunnelState == .connected, let port = tunnel?.localPort {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("127.0.0.1:\(port)", forType: .string)
                        } label: {
                            Label("Скопіювати адресу", systemImage: "doc.on.doc")
                        }
                        .help("127.0.0.1:\(port) — для ручного підключення іншим клієнтом")
                    }

                    if tunnelState.isActive {
                        Button(role: .destructive) {
                            state.closeTunnel(for: instance)
                        } label: {
                            Label("Закрити тунель", systemImage: "xmark.circle")
                        }
                    } else {
                        Button {
                            state.openTunnel(for: instance)
                        } label: {
                            Label("Тільки тунель", systemImage: "link")
                        }
                        .help("Відкрити тунель без запуску RDP-клієнта")
                    }
                }

                switch settings.backend {
                case .windowsApp where !WindowsAppLauncher.isInstalled:
                    Label("Windows App не встановлено — встановіть з App Store.", systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                case .freeRDP:
                    FreeRDPStatusView()
                default:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
    }
}

struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
    }
}

struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}
