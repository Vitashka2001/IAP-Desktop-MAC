import AppKit
import SwiftUI

struct InstanceDetailView: View {
    @Environment(AppState.self) private var state
    let instance: ComputeInstance

    enum Tab: Hashable { case overview, settings }

    // Атрибут @State у SDK macOS 27 — макрос, якого немає в Command Line Tools; див. README.
    // Звичайний сегментований перемикач замість TabView: TabView після запуску
    // іноді пропускав перше натискання на вкладку.
    private let tabState = State(initialValue: Tab.overview)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 16)

            Picker(String(localized: "Розділ"), selection: tabState.projectedValue) {
                Text(String(localized: "Огляд")).tag(Tab.overview)
                Text(String(localized: "Налаштування підключення")).tag(Tab.settings)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .frame(maxWidth: .infinity)

            Group {
                switch tabState.wrappedValue {
                case .overview:
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            TunnelPanel(instance: instance, tunnel: state.tunnel(for: instance))
                            instanceInfo
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .settings:
                    ConnectionSettingsView(instance: instance)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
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
        GroupBox(String(localized: "Віртуальна машина")) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                InfoRow(label: String(localized: "Проєкт"), value: state.selectedProjectID)
                InfoRow(label: String(localized: "Зона"), value: instance.zone)
                InfoRow(label: String(localized: "ОС"), value: instance.osDescription)
                InfoRow(label: String(localized: "Тип машини"), value: instance.machineType ?? "—")
                InfoRow(label: String(localized: "Внутрішня IP"), value: instance.internalIP ?? "—")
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
        GroupBox(String(localized: "IAP-тунель")) {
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
                    InfoRow(label: String(localized: "RDP-клієнт"), value: settings.backend.title)
                    InfoRow(
                        label: String(localized: "Користувач"),
                        value: settings.qualifiedUsername.isEmpty ? String(localized: "не задано (буде запит при вході)") : settings.qualifiedUsername
                    )
                    InfoRow(label: String(localized: "Локальний порт"), value: tunnel.map { "127.0.0.1:\($0.localPort)" } ?? "—")
                    InfoRow(label: String(localized: "Порт сервера"), value: String(tunnel?.remotePort ?? settings.serverPort))
                    InfoRow(label: String(localized: "Перепідключень"), value: String(tunnel?.reconnectCount ?? 0))
                    let freeRDPCount = state.freeRDPSessions.count(for: instance.key(project: state.selectedProjectID))
                    if freeRDPCount > 0 {
                        InfoRow(label: String(localized: "Сесій FreeRDP"), value: String(freeRDPCount))
                    }
                    if let connectedAt = tunnel?.connectedAt {
                        InfoRow(label: String(localized: "Підключено о"), value: connectedAt.formatted(date: .omitted, time: .standard))
                    }
                }

                let rdpOpen = state.isRDPOpen(for: instance)
                HStack(spacing: 10) {
                    if rdpOpen {
                        Button(role: .destructive) {
                            state.closeConnection(for: instance)
                        } label: {
                            Label(String(localized: "Закрити RDP"), systemImage: "stop.circle.fill")
                                .frame(minWidth: 110)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.large)
                        .hoverLift()
                        .help(settings.backend == .windowsApp
                            ? String(localized: "Закрити тунель і Windows App")
                            : String(localized: "Закрити тунель і вікно FreeRDP"))
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                    } else {
                        Button {
                            Task { await state.openRDP(for: instance) }
                        } label: {
                            Label(String(localized: "Відкрити RDP"), systemImage: "play.display")
                                .frame(minWidth: 110)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .hoverLift()
                        .disabled(tunnelState.isPending)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }

                    if tunnelState == .connected, let port = tunnel?.localPort {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("127.0.0.1:\(port)", forType: .string)
                        } label: {
                            Label(String(localized: "Скопіювати адресу"), systemImage: "doc.on.doc")
                        }
                        .controlSize(.large)
                        .hoverLift()
                        .help(String(localized: "127.0.0.1:\(String(port)) — для ручного підключення іншим клієнтом"))
                    }

                    if tunnelState.isActive {
                        Button(role: .destructive) {
                            state.closeTunnelOnly(for: instance)
                        } label: {
                            Label(String(localized: "Закрити тунель"), systemImage: "xmark.circle")
                        }
                        .controlSize(.large)
                        .hoverLift()
                        .help(rdpOpen
                            ? String(localized: "Закрити тільки тунель; RDP-клієнт лишиться відкритим, але сесія розірветься")
                            : String(localized: "Зупинити тунель"))
                    } else {
                        Button {
                            state.openTunnel(for: instance)
                        } label: {
                            Label(String(localized: "Тільки тунель"), systemImage: "link")
                        }
                        .controlSize(.large)
                        .hoverLift()
                        .help(String(localized: "Відкрити тунель без запуску RDP-клієнта"))
                    }
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: rdpOpen)

                let key = instance.key(project: state.selectedProjectID)
                if rdpOpen, settings.backend == .freeRDP, state.freeRDPSessions.isStarting(key) {
                    RDPProgressCard(instanceName: instance.name)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if let error = state.rdpErrors[key] {
                    RDPErrorCard(message: error) { state.dismissRDPError(for: instance) }
                        .transition(.opacity)
                }

                switch settings.backend {
                case .windowsApp where !WindowsAppLauncher.isInstalled:
                    Label(String(localized: "Windows App не встановлено — встановіть з App Store."), systemImage: "info.circle")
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

/// Перші секунди після запуску FreeRDP.
private struct RDPProgressCard: View {
    let instanceName: String

    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Запускаю FreeRDP для \(instanceName)…"))
                    .font(.callout.weight(.medium))
                Text(String(localized: "Якщо підключитися не вдасться, причина з'явиться тут."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
        }
    }
}

/// Остання помилка RDP-клієнта (раніше її показував тільки діалог FreeRDP).
private struct RDPErrorCard: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Не вдалося підключитися"))
                    .font(.callout.weight(.semibold))
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .hoverHighlight()
            .help(String(localized: "Сховати"))
        }
        .padding(12)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.red.opacity(0.25), lineWidth: 1)
        }
    }
}
