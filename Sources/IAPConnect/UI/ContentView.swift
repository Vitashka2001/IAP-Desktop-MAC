import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 400)
        } detail: {
            DetailWithLog {
                detailContent
            }
        }
        .onChange(of: state.tunnels.activeTunnels.count, initial: true) { _, count in
            // Кількість активних тунелів — на іконці в Dock.
            NSApp.dockTile.badgeLabel = count > 0 ? String(count) : nil
        }
        // Без окремого фону смуги заголовка: інакше над деталями видно світлу смугу з лінією,
        // яка не збігається з бічною панеллю.
        .toolbarBackground(.hidden, for: .windowToolbar)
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

/// Деталі ВМ зверху, журнал знизу з перетягуваним розділювачем.
/// Замість VSplitView: той ділить висоту навпіл і не має розумної типової висоти журналу.
private struct DetailWithLog<Detail: View>: View {
    @ViewBuilder let detail: Detail

    private static var defaultsKey: String { "logPanelHeight" }
    static var defaultHeight: CGFloat { 150 }
    private static var minHeight: CGFloat { 80 }
    private static var minDetailHeight: CGFloat { 260 }

    // Атрибут @State у SDK macOS 27 — макрос, якого немає в Command Line Tools; див. README.
    private let logHeightState = State(initialValue: {
        let saved = UserDefaults.standard.double(forKey: "logPanelHeight")
        return saved > 0 ? CGFloat(saved) : 150
    }())
    private let dragStartState = State<CGFloat?>(initialValue: nil)

    private var logHeight: CGFloat {
        get { logHeightState.wrappedValue }
        nonmutating set { logHeightState.wrappedValue = newValue }
    }

    var body: some View {
        GeometryReader { geometry in
            let maxHeight = max(Self.minHeight, geometry.size.height - Self.minDetailHeight)
            let height = min(max(logHeight, Self.minHeight), maxHeight)
            VStack(spacing: 0) {
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                SplitHandle()
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = dragStartState.wrappedValue ?? height
                                dragStartState.wrappedValue = start
                                logHeight = min(max(start - value.translation.height, Self.minHeight), maxHeight)
                            }
                            .onEnded { _ in
                                dragStartState.wrappedValue = nil
                                UserDefaults.standard.set(Double(logHeight), forKey: Self.defaultsKey)
                            }
                    )
                    .onTapGesture(count: 2) {
                        logHeight = Self.defaultHeight
                        UserDefaults.standard.removeObject(forKey: Self.defaultsKey)
                    }
                LogView()
                    .frame(height: height)
            }
        }
    }
}

/// Тонка лінія-розділювач із ширшою зоною захоплення і курсором «вгору-вниз».
private struct SplitHandle: View {
    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            .help("Перетягніть, щоб змінити висоту журналу; подвійний клік — типова висота")
    }
}
