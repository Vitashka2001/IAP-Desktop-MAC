import SwiftUI

struct SidebarView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state

        VStack(spacing: 0) {
            ProjectSelectorView()
                .padding(.horizontal, 10)
                .padding(.vertical, 8)

            List(selection: $state.selectedInstanceID) {
                Section("Віртуальні машини") {
                    ForEach(state.instances) { instance in
                        InstanceRow(instance: instance, tunnel: state.tunnel(for: instance))
                            .tag(instance.id)
                    }
                }
            }
            .overlay { listOverlay }

            Divider()
            AccountFooterView()
                .padding(10)
        }
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await state.refreshInstances() }
                } label: {
                    Label("Оновити", systemImage: "arrow.clockwise")
                }
                .help("Оновити список ВМ (⌘R)")
                .disabled(!state.gcloudStatus.isReady || state.selectedProjectID.isEmpty || state.isLoadingInstances)
            }
        }
    }

    @ViewBuilder
    private var listOverlay: some View {
        if state.isLoadingInstances && state.instances.isEmpty {
            ProgressView()
        } else if let error = state.instancesError, state.instances.isEmpty {
            ContentUnavailableView {
                Label("Помилка", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error).textSelection(.enabled)
            }
        } else if state.instances.isEmpty && !state.selectedProjectID.isEmpty && state.gcloudStatus.isReady {
            ContentUnavailableView("Немає ВМ", systemImage: "server.rack")
        }
    }
}

struct InstanceRow: View {
    let instance: ComputeInstance
    let tunnel: IAPTunnel?

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(instance.status.color)
                .frame(width: 9, height: 9)
                .help(instance.rawStatus)

            VStack(alignment: .leading, spacing: 1) {
                Text(instance.name)
                    .lineLimit(1)
                Text("\(instance.zone) · \(instance.osDescription)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let tunnel, tunnel.state.isActive {
                Image(systemName: tunnel.state == .connected ? "link" : "ellipsis")
                    .foregroundStyle(tunnel.state.color)
                    .help("\(tunnel.state.title) · порт \(tunnel.localPort)")
            }
        }
        .padding(.vertical, 2)
    }
}

/// Поле з ID проєкту (можна ввести вручну) + меню зі списком проєктів.
struct ProjectSelectorView: View {
    @Environment(AppState.self) private var state
    // Атрибут @State у SDK macOS 27 — макрос, якого немає в Command Line Tools; див. README.
    private let draftState = State(initialValue: "")
    private var draft: String {
        get { draftState.wrappedValue }
        nonmutating set { draftState.wrappedValue = newValue }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "folder")
                .foregroundStyle(.secondary)
            TextField("ID проєкту", text: draftState.projectedValue)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await state.selectProject(draft) } }

            Menu {
                if state.projects.isEmpty {
                    Text(state.projectsError == nil ? "Список проєктів порожній" : "Не вдалося отримати список")
                }
                ForEach(state.projects) { project in
                    Button(project.displayName) {
                        draft = project.projectId
                        Task { await state.selectProject(project.projectId) }
                    }
                }
                Divider()
                Button("Оновити список проєктів") {
                    Task { await state.loadProjects() }
                }
            } label: {
                Image(systemName: "chevron.down")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(!state.gcloudStatus.isReady)
        }
        .onAppear { draft = state.selectedProjectID }
        .onChange(of: state.selectedProjectID) { _, newValue in draft = newValue }
    }
}

struct AccountFooterView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: state.activeAccount == nil ? "person.crop.circle.badge.exclamationmark" : "person.crop.circle.fill")
                .font(.title2)
                .foregroundStyle(state.activeAccount == nil ? .orange : .accentColor)

            VStack(alignment: .leading, spacing: 1) {
                Text(state.activeAccount ?? "Не виконано вхід")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text("Акаунт gcloud")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            if state.isLoggingIn {
                ProgressView().controlSize(.small)
                Button("Скасувати") { state.cancelLogin() }
            } else if state.activeAccount == nil {
                Button("Увійти") { state.login() }
                    .disabled(!state.gcloudStatus.isReady)
            } else {
                Menu {
                    ForEach(state.accounts, id: \.account) { account in
                        Button {
                            Task { await state.switchAccount(to: account.account) }
                        } label: {
                            if account.isActive {
                                Label(account.account, systemImage: "checkmark")
                            } else {
                                Text(account.account)
                            }
                        }
                    }
                    Divider()
                    Button("Увійти іншим акаунтом…") { state.login() }
                    Button("Оновити") { Task { await state.refreshAccounts() } }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }
}

extension InstanceStatus {
    var color: Color {
        switch self {
        case .running: return .green
        case .stopped: return .gray
        case .transitioning: return .orange
        case .unknown: return .secondary
        }
    }
}

extension TunnelState {
    var color: Color {
        switch self {
        case .connected: return .green
        case .connecting: return .orange
        case .failed: return .red
        case .stopped: return .secondary
        }
    }
}
