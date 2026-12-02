import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 400)
        } detail: {
            VSplitView {
                detailContent
                    .frame(minHeight: 280, maxHeight: .infinity)
                LogView()
                    .frame(minHeight: 120, idealHeight: 180, maxHeight: .infinity)
            }
        }
        .onChange(of: state.tunnels.activeTunnels.count, initial: true) { _, count in
            // Кількість активних тунелів — на іконці в Dock.
            NSApp.dockTile.badgeLabel = count > 0 ? String(count) : nil
        }
        .sheet(item: credentialsBinding) { request in
            CredentialsSheet(request: request)
                .environment(state)
        }
    }

    /// Закриття аркуша (Esc) = скасування входу.
    private var credentialsBinding: Binding<CredentialsRequest?> {
        Binding(
            get: { state.credentialsRequest },
            set: { if $0 == nil { state.completeCredentials(nil) } }
        )
    }

    @ViewBuilder
    private var detailContent: some View {
        switch state.gcloudStatus {
        case .unknown, .searching:
            ProgressView("Шукаю gcloud…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .notFound, .invalidCustomPath, .broken:
            GCloudProblemView()
        case .ready:
            if let instance = state.selectedInstance {
                InstanceDetailView(instance: instance)
            } else {
                ContentUnavailableView(
                    "Оберіть ВМ",
                    systemImage: "desktopcomputer",
                    description: Text(state.selectedProjectID.isEmpty
                        ? "Вкажіть проєкт ліворуч."
                        : "Оберіть віртуальну машину зі списку ліворуч.")
                )
            }
        }
    }
}

/// Показується, коли gcloud не знайдено або він не запускається.
struct GCloudProblemView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: "exclamationmark.triangle.fill")
                .font(.title2.bold())
                .foregroundStyle(.orange)

            Text(message)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if case .notFound = state.gcloudStatus {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Перевірені шляхи:").font(.headline)
                    ForEach(GCloudLocator.candidatePaths(), id: \.self) { path in
                        Text(path).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }

            HStack {
                SettingsLink {
                    Text("Вказати шлях до gcloud…")
                }
                .hoverLift()
                Button("Шукати знову") {
                    Task { await state.reloadGCloud() }
                }
                .hoverLift()
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var title: String {
        switch state.gcloudStatus {
        case .broken: return "gcloud не запускається"
        default: return "gcloud не знайдено"
        }
    }

    private var message: String {
        switch state.gcloudStatus {
        case .notFound:
            return "Встановіть Google Cloud CLI (https://cloud.google.com/sdk/docs/install) або вкажіть шлях до gcloud вручну в Налаштуваннях."
        case .invalidCustomPath(let path):
            return "За вказаним у Налаштуваннях шляхом немає виконуваного gcloud:\n\(path)"
        case .broken(let path, let message):
            return "\(path)\n\n\(message)"
        default:
            return ""
        }
    }
}
