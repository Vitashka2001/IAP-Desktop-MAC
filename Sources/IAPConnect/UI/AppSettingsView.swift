import AppKit
import SwiftUI

/// Вікно «Налаштування» (⌘,): шляхи до gcloud і FreeRDP.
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

    var body: some View {
        Form {
            Section("Google Cloud CLI") {
                LabeledContent("Стан") {
                    statusView
                }

                TextField("Шлях до gcloud", text: customPathState.projectedValue, prompt: Text("Автоматичний пошук"))
                    .font(.system(.body, design: .monospaced))

                Text("Можна вказати сам бінарник gcloud або каталог google-cloud-sdk. Порожнє поле — автоматичний пошук у /opt/homebrew/bin, /usr/local/bin, ~/google-cloud-sdk/bin.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Button("Обрати…", action: choosePath)
                        .hoverLift()
                    Button("Скинути") {
                        customPath = ""
                        Task { await state.setCustomGCloudPath(nil) }
                    }
                    .hoverLift()
                    Spacer()
                    Button("Застосувати й перевірити") {
                        Task { await state.setCustomGCloudPath(customPath) }
                    }
                    .keyboardShortcut(.defaultAction)
                    .hoverLift()
                }
            }

            Section("FreeRDP") {
                LabeledContent("Стан") {
                    if let url = state.freeRDPExecutable {
                        Label(url.path, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .textSelection(.enabled)
                    } else {
                        Label("Не знайдено — \(FreeRDPLocator.installHint)", systemImage: "xmark.circle.fill")
                            .foregroundStyle(.red)
                    }
                }
                TextField("Шлях до FreeRDP", text: freeRDPPathState.projectedValue, prompt: Text("Автоматичний пошук (sdl-freerdp)"))
                    .font(.system(.body, design: .monospaced))
                HStack {
                    Button("Скинути") {
                        freeRDPPath = ""
                        state.setCustomFreeRDPPath(nil)
                    }
                    .hoverLift()
                    Spacer()
                    Button("Застосувати") { state.setCustomFreeRDPPath(freeRDPPath) }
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
            Label("Не знайдено", systemImage: "xmark.circle.fill").foregroundStyle(.red)
        case .invalidCustomPath:
            Label("Невірний шлях", systemImage: "xmark.circle.fill").foregroundStyle(.red)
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
        panel.message = "Оберіть файл gcloud або каталог google-cloud-sdk"
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        if panel.runModal() == .OK, let url = panel.url {
            customPath = url.path
        }
    }
}
