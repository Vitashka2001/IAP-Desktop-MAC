import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var state

    // Атрибут @State у SDK macOS 27 — макрос, якого немає в Command Line Tools; див. README.
    private let sidebarWidthState = State(initialValue: ColumnResizeHandle.savedWidth)
    private var sidebarWidth: CGFloat { sidebarWidthState.wrappedValue }

    var body: some View {
        // Власна бічна панель замість NavigationSplitView: на macOS 26+ системна панель при
        // розгортанні лише зсуває деталі, а потім різко перемальовує їх на нову ширину.
        // Тут ширину деталей анімує сам SwiftUI — покадрово й плавно.
        HStack(spacing: 0) {
            if state.isSidebarVisible {
                // Розділювач — накладка на правому краї панелі: рухається разом із нею одним шаром.
                SidebarView()
                    .frame(width: sidebarWidth)
                    .background(SidebarMaterial())
                    .overlay(alignment: .trailing) {
                        ColumnResizeHandle(width: sidebarWidthState.projectedValue)
                    }
                    .zIndex(1)
                    .transition(.move(edge: .leading))
            }
            DetailWithLog {
                detailContent
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .clipped()
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    state.toggleSidebar()
                } label: {
                    Label(String(localized: "Бічна панель"), systemImage: "sidebar.left")
                }
                .help(state.isSidebarVisible ? String(localized: "Сховати бічну панель (⌃⌘S)") : String(localized: "Показати бічну панель (⌃⌘S)"))

                Button {
                    Task { await state.refreshInstances() }
                } label: {
                    Label(String(localized: "Оновити"), systemImage: "arrow.clockwise")
                }
                .help(String(localized: "Оновити список ВМ (⌘R)"))
                .disabled(!state.gcloudStatus.isReady || state.selectedProjectID.isEmpty || state.isLoadingInstances)
            }
        }
        .task {
            // Інакше macOS при запуску ставить курсор у перше поле (ID проєкту).
            // Фокус ставиться трохи згодом після появи вікна, тож перевіряємо кілька разів.
            for delay in [0, 150, 400] {
                try? await Task.sleep(for: .milliseconds(delay))
                ClickFocusMonitor.clearTextFocusInMainWindow()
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
            ProgressView(String(localized: "Шукаю gcloud…"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .notFound, .invalidCustomPath, .broken:
            GCloudProblemView()
        case .ready:
            if let instance = state.selectedInstance {
                InstanceDetailView(instance: instance)
            } else {
                ContentUnavailableView(
                    String(localized: "Оберіть ВМ"),
                    systemImage: "desktopcomputer",
                    description: Text(state.selectedProjectID.isEmpty
                        ? String(localized: "Вкажіть проєкт ліворуч.")
                        : String(localized: "Оберіть віртуальну машину зі списку ліворуч."))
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
                    Text(String(localized: "Перевірені шляхи:")).font(.headline)
                    ForEach(GCloudLocator.candidatePaths(), id: \.self) { path in
                        Text(path).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }

            HStack {
                SettingsLink {
                    Text(String(localized: "Вказати шлях до gcloud…"))
                }
                .hoverLift()
                Button(String(localized: "Шукати знову")) {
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
        case .broken: return String(localized: "gcloud не запускається")
        default: return String(localized: "gcloud не знайдено")
        }
    }

    private var message: String {
        switch state.gcloudStatus {
        case .notFound:
            return String(localized: "Встановіть Google Cloud CLI (https://cloud.google.com/sdk/docs/install) або вкажіть шлях до gcloud вручну в Налаштуваннях.")
        case .invalidCustomPath(let path):
            return String(localized: "За вказаним у Налаштуваннях шляхом немає виконуваного gcloud:\n\(path)")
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
            .help(String(localized: "Перетягніть, щоб змінити висоту журналу; подвійний клік — типова висота"))
    }
}

/// Напівпрозорий фон бічної панелі, як у системних програм.
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Вертикальний розділювач між бічною панеллю і деталями: перетягування змінює ширину панелі.
private struct ColumnResizeHandle: View {
    @Binding var width: CGFloat

    static let range: ClosedRange<CGFloat> = 220...420
    private static let defaultsKey = "sidebarWidth"

    static var savedWidth: CGFloat {
        let saved = UserDefaults.standard.double(forKey: defaultsKey)
        return saved > 0 ? min(max(CGFloat(saved), range.lowerBound), range.upperBound) : 280
    }

    private let dragStartState = State<CGFloat?>(initialValue: nil)

    var body: some View {
        // Лінія товщиною 1 pt точно по краю панелі; зона захоплення — 7 pt.
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .frame(width: 7)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .offset(x: 3.5)
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStartState.wrappedValue ?? width
                        dragStartState.wrappedValue = start
                        width = min(max(start + value.translation.width, Self.range.lowerBound), Self.range.upperBound)
                    }
                    .onEnded { _ in
                        dragStartState.wrappedValue = nil
                        UserDefaults.standard.set(Double(width), forKey: Self.defaultsKey)
                    }
            )
    }
}
