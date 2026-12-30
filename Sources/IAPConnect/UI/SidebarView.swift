import SwiftUI

struct SidebarView: View {
    @Environment(AppState.self) private var state
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var state = state

        List(selection: $state.selectedInstanceID) {
            Section {
                ForEach(state.filteredInstances) { instance in
                    InstanceRow(
                        instance: instance,
                        tunnel: state.tunnel(for: instance),
                        rdpOpen: state.isRDPOpen(for: instance)
                    )
                    .tag(instance.id)
                }
            } header: {
                HStack {
                    Text(String(localized: "Віртуальні машини"))
                    Spacer()
                    if state.isLoadingInstances && !state.instances.isEmpty {
                        ProgressView().controlSize(.mini)
                    }
                }
            }

            let active = state.tunnels.activeTunnels
            if !active.isEmpty {
                Section(String(localized: "Активні тунелі (\(active.count))")) {
                    ForEach(active) { tunnel in
                        ActiveTunnelRow(tunnel: tunnel, showProject: tunnel.key.project != state.selectedProjectID)
                    }
                }
            }
        }
        // Вибір ВМ (клік у списку) завершує пошук — фокус переходить до списку.
        .onChange(of: state.selectedInstanceID) { _, _ in searchFocused = false }
        .onChange(of: state.searchFocusRequest) { _, _ in searchFocused = true }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .overlay { listOverlay }
        // Верх і низ — через safeAreaInset, а не VStack навколо List: так NavigationSplitView
        // анімує бічну панель цілком, без «виїжджання» вмісту при розгортанні.
        .safeAreaInset(edge: .top, spacing: 0) {
            // Власне поле пошуку замість .searchable(placement: .sidebar): системне поле
            // анімується окремо від панелі й давало ривок при розгортанні (особливо на зовнішньому моніторі).
            VStack(spacing: 8) {
                ProjectSelectorView()
                SidebarSearchField(text: $state.instanceFilter, isFocused: $searchFocused)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                AccountFooterView()
                    .padding(10)
                AppVersionBar()
                    .padding(.horizontal, 10)
                    .padding(.bottom, 7)
            }
        }
    }

    @ViewBuilder
    private var listOverlay: some View {
        if state.isLoadingInstances && state.instances.isEmpty {
            ProgressView()
        } else if let error = state.instancesError, state.instances.isEmpty {
            ContentUnavailableView {
                Label(String(localized: "Помилка"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(error).textSelection(.enabled)
            }
        } else if state.instances.isEmpty && !state.selectedProjectID.isEmpty && state.gcloudStatus.isReady {
            ContentUnavailableView(String(localized: "Немає ВМ"), systemImage: "server.rack")
        } else if !state.instances.isEmpty && state.filteredInstances.isEmpty {
            ContentUnavailableView.search(text: state.instanceFilter)
        }
    }
}

struct InstanceRow: View {
    let instance: ComputeInstance
    let tunnel: IAPTunnel?
    var rdpOpen = false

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
                Image(systemName: tunnel.state != .connected ? "ellipsis" : (rdpOpen ? "play.display" : "link"))
                    .foregroundStyle(tunnel.state.color)
                    .help(rdpOpen ? String(localized: "RDP відкрито · порт \(String(tunnel.localPort))") : String(localized: "\(tunnel.state.title) · порт \(String(tunnel.localPort))"))
            }
        }
        .padding(.vertical, 2)
    }
}

/// Рядок у розділі «Активні тунелі»: видно всі тунелі, навіть з інших проєктів.
struct ActiveTunnelRow: View {
    @Environment(AppState.self) private var state
    let tunnel: IAPTunnel
    let showProject: Bool

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(tunnel.state.color)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(tunnel.key.name).lineLimit(1)
                Text(verbatim: showProject ? "\(tunnel.key.project) · :\(tunnel.localPort)" : "127.0.0.1:\(tunnel.localPort)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .help(tunnel.state.title)
            Spacer(minLength: 4)
            if tunnel.reconnectCount > 0 {
                Text("↻\(tunnel.reconnectCount)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .help(String(localized: "Перепідключень: \(tunnel.reconnectCount)"))
            }
            let rdpOpen = state.isRDPOpen(tunnel.key)
            if rdpOpen {
                Image(systemName: "play.display")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(String(localized: "RDP відкрито"))
            }
            Button {
                state.closeConnection(tunnel.key)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .hoverHighlight()
            .help(rdpOpen ? String(localized: "Закрити RDP і тунель") : String(localized: "Закрити тунель"))
        }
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
            TextField(String(localized: "ID проєкту"), text: draftState.projectedValue)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await state.selectProject(draft) } }

            Menu {
                if state.projects.isEmpty {
                    Text(state.projectsError == nil ? String(localized: "Список проєктів порожній") : String(localized: "Не вдалося отримати список"))
                }
                ForEach(state.projects) { project in
                    Button(project.displayName) {
                        draft = project.projectId
                        Task { await state.selectProject(project.projectId) }
                    }
                }
                Divider()
                Button(String(localized: "Оновити список проєктів")) {
                    Task { await state.loadProjects() }
                }
            } label: {
                Image(systemName: "chevron.down")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .hoverHighlight()
            .disabled(!state.gcloudStatus.isReady)
        }
        .onAppear { draft = state.selectedProjectID }
        .onChange(of: state.selectedProjectID) { _, newValue in draft = newValue }
    }
}

/// Версія програми (відкриває опис змін) і швидкий доступ до «Початку роботи».
struct AppVersionBar: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 4) {
            Button {
                NSWorkspace.shared.open(AppState.releaseNotesURL)
            } label: {
                Text(String(localized: "Версія \(AppState.appVersion)"))
            }
            .buttonStyle(.plain)
            .hoverHighlight()
            .help(String(localized: "Що нового в цій версії (відкриється GitHub)"))

            Spacer(minLength: 4)

            Button {
                openWindow(id: GetStartedMenuItem.windowID)
            } label: {
                Label(String(localized: "Початок роботи"), systemImage: "questionmark.circle")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.plain)
            .hoverHighlight()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

struct AccountFooterView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 8) {
            let attention = state.activeAccount == nil || state.needsReauth
            Image(systemName: attention ? "person.crop.circle.badge.exclamationmark" : "person.crop.circle.fill")
                .font(.title2)
                .foregroundStyle(attention ? Color.orange : Color.accentColor)

            VStack(alignment: .leading, spacing: 1) {
                Text(state.activeAccount ?? String(localized: "Не виконано вхід"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text(state.needsReauth ? String(localized: "Потрібен повторний вхід") : String(localized: "Акаунт gcloud"))
                    .font(.caption)
                    .foregroundStyle(state.needsReauth ? Color.orange : Color.secondary)
            }

            Spacer(minLength: 4)

            if state.isLoggingIn {
                ProgressView().controlSize(.small)
                Button(String(localized: "Скасувати")) { state.cancelLogin() }
                    .hoverLift()
            } else if state.needsReauth {
                Button(String(localized: "Увійти знову")) { state.login() }
                    .buttonStyle(.borderedProminent)
                    .hoverLift()
                    .disabled(!state.gcloudStatus.isReady)
            } else if state.activeAccount == nil {
                Button(String(localized: "Увійти")) { state.login() }
                    .buttonStyle(.borderedProminent)
                    .hoverLift()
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
                    Button(String(localized: "Увійти іншим акаунтом…")) { state.login() }
                    Button(String(localized: "Оновити")) { Task { await state.refreshAccounts() } }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .hoverHighlight()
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
        case .connecting, .reconnecting: return .orange
        case .failed: return .red
        case .stopped: return .secondary
        }
    }
}

/// Поле пошуку ВМ у бічній панелі: підсвічується, поки в ньому курсор;
/// Esc очищає пошук і знімає фокус.
struct SidebarSearchField: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        let focused = isFocused.wrappedValue
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(focused ? Color.accentColor : Color.secondary)
            TextField(String(localized: "Пошук ВМ"), text: $text)
                .textFieldStyle(.plain)
                .focused(isFocused)
                .onExitCommand {
                    text = ""
                    isFocused.wrappedValue = false
                }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Очистити пошук"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            Color.primary.opacity(focused ? 0.09 : 0.06),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(focused ? 0.8 : 0), lineWidth: 1.5)
        }
        .animation(.easeOut(duration: 0.12), value: focused)
        .help(String(localized: "Пошук ВМ (⌘F); Esc — очистити"))
    }
}
