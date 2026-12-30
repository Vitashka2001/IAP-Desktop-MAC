import AppKit
import SwiftUI

/// Вікно «Налаштування» (⌘,): мова, шляхи до gcloud і FreeRDP.
struct AppSettingsView: View {
    @Environment(AppState.self) private var state
    // Атрибут @State у SDK macOS 27 — макрос, якого немає в Command Line Tools; див. README.
    private let customPathState = State(initialValue: "")
    private var customPath: String {
        get { customPathState.wrappedValue }
        nonmutating set { customPathState.wrappedValue = newValue }
    }

    private let freeRDPPathState = State(initialValue: "")
    private var freeRDPPath: String {
        get { freeRDPPathState.wrappedValue }
        nonmutating set { freeRDPPathState.wrappedValue = newValue }
    }

    private let languageState = State(initialValue: AppLanguage.current)

    var body: some View {
        Form {
            Section(String(localized: "Мова")) {
                Picker(String(localized: "Мова інтерфейсу"), selection: Binding(
                    get: { languageState.wrappedValue },
                    set: { languageState.wrappedValue = $0; AppLanguage.select($0) }
                )) {
                    ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                }
                if languageNeedsRelaunch {
                    HStack {
                        Text(String(localized: "Нова мова застосується після перезапуску програми."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if AppLanguage.canRelaunch {
                            Button(String(localized: "Перезапустити")) { AppLanguage.relaunch() }
                                .hoverLift()
                        }
                    }
                }
            }

            Section("Google Cloud CLI") {
                LabeledContent(String(localized: "Стан")) {
                    statusView
                }

                TextField(String(localized: "Шлях до gcloud"), text: customPathState.projectedValue, prompt: Text(String(localized: "Автоматичний пошук")))
                    .font(.system(.body, design: .monospaced))

                Text(String(localized: "Можна вказати сам бінарник gcloud або каталог google-cloud-sdk. Порожнє поле — автоматичний пошук у /opt/homebrew/bin, /usr/local/bin, ~/google-cloud-sdk/bin."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Button(String(localized: "Обрати…"), action: choosePath)
                        .hoverLift()
                    Button(String(localized: "Скинути")) {
                        customPath = ""
                        Task { await state.setCustomGCloudPath(nil) }
                    }
                    .hoverLift()
                    Spacer()
                    Button(String(localized: "Застосувати й перевірити")) {
                        Task { await state.setCustomGCloudPath(customPath) }
                    }
                    .keyboardShortcut(.defaultAction)
                    .hoverLift()
                }
            }

            Section("FreeRDP") {
                LabeledContent(String(localized: "Стан")) {
                    if let path = state.shownFreeRDPPath {
                        Label(path, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .textSelection(.enabled)
                    } else {
                        HStack {
                            Label(String(localized: "Не знайдено"), systemImage: "xmark.circle.fill")
                                .foregroundStyle(.red)
                            InstallButton(component: .freeRDP)
                        }
                    }
                }
                TextField(String(localized: "Шлях до FreeRDP"), text: freeRDPPathState.projectedValue, prompt: Text(String(localized: "Автоматичний пошук (sdl-freerdp)")))
                    .font(.system(.body, design: .monospaced))
                HStack {
                    Button(String(localized: "Скинути")) {
                        freeRDPPath = ""
                        state.setCustomFreeRDPPath(nil)
                    }
                    .hoverLift()
                    Spacer()
                    Button(String(localized: "Застосувати")) { state.setCustomFreeRDPPath(freeRDPPath) }
                        .hoverLift()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            customPath = state.preferences.gcloudPath ?? ""
            freeRDPPath = state.preferences.freeRDPPath ?? ""
        }
    }

    /// Обрана мова відрізняється від тієї, якою показано інтерфейс зараз.
    private var languageNeedsRelaunch: Bool {
        languageState.wrappedValue.effective != AppLanguage.active
    }

    @ViewBuilder
    private var statusView: some View {
        switch state.gcloudStatus {
        case .unknown, .searching:
            ProgressView().controlSize(.small)
        case .ready(let path, let version):
            VStack(alignment: .trailing) {
                Label("gcloud \(version)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Text(path).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
        case .notFound:
            HStack {
                Label(String(localized: "Не знайдено"), systemImage: "xmark.circle.fill").foregroundStyle(.red)
                InstallButton(component: .gcloud)
            }
        case .invalidCustomPath:
            Label(String(localized: "Невірний шлях"), systemImage: "xmark.circle.fill").foregroundStyle(.red)
        case .broken(_, let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .lineLimit(3)
        }
    }

    private func choosePath() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        panel.message = String(localized: "Оберіть файл gcloud або каталог google-cloud-sdk")
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        if panel.runModal() == .OK, let url = panel.url {
            customPath = url.path
        }
    }
}
