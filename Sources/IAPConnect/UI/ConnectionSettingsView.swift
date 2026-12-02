import AppKit
import Observation
import SwiftUI

/// Чернетка налаштувань однієї ВМ: зміни застосовуються кнопкою «Зберегти».
@MainActor
@Observable
final class ConnectionSettingsEditor {
    let instanceName: String
    let projectID: String
    var draft: ConnectionSettings
    private(set) var saved: ConnectionSettings
    /// Новий пароль; порожньо — не змінювати збережений.
    var newPassword = ""
    private(set) var hasStoredPassword = false

    init(settings: ConnectionSettings, instanceName: String, projectID: String) {
        self.draft = settings
        self.saved = settings
        self.instanceName = instanceName
        self.projectID = projectID
    }

    var isDirty: Bool { draft != saved || !newPassword.isEmpty }

    func refreshPasswordStatus(using state: AppState, instance: ComputeInstance) {
        hasStoredPassword = state.hasStoredPassword(for: instance, username: draft.username.trimmingCharacters(in: .whitespaces))
    }

    func save(using state: AppState, instance: ComputeInstance) {
        draft.username = draft.username.trimmingCharacters(in: .whitespaces)
        draft.domain = draft.domain.trimmingCharacters(in: .whitespaces)
        if state.saveConnectionSettings(draft, newPassword: newPassword, for: instance) {
            saved = draft
            newPassword = ""
            refreshPasswordStatus(using: state, instance: instance)
        }
    }

    func revert(using state: AppState, instance: ComputeInstance) {
        draft = saved
        newPassword = ""
        refreshPasswordStatus(using: state, instance: instance)
    }

    func deletePassword(using state: AppState, instance: ComputeInstance) {
        state.deleteStoredPassword(for: instance, username: saved.username)
        refreshPasswordStatus(using: state, instance: instance)
    }

    func resetToDefaults(using state: AppState, instance: ComputeInstance) {
        state.resetConnectionSettings(for: instance)
        draft = state.connectionSettings(for: instance)
        saved = draft
        newPassword = ""
        refreshPasswordStatus(using: state, instance: instance)
    }
}

struct ConnectionSettingsView: View {
    @Environment(AppState.self) private var state
    let instance: ComputeInstance

    // Атрибут @State у SDK macOS 27 — макрос, якого немає в Command Line Tools; див. README.
    private let editorState = State<ConnectionSettingsEditor?>(initialValue: nil)
    private var editor: ConnectionSettingsEditor? {
        get { editorState.wrappedValue }
        nonmutating set { editorState.wrappedValue = newValue }
    }

    /// Ревізія — щоб підхопити налаштування, збережені з вікна входу.
    private var editorID: String { "\(state.selectedProjectID)/\(instance.name)#\(state.settingsRevision)" }

    var body: some View {
        Group {
            if let editor, editor.projectID == state.selectedProjectID, editor.instanceName == instance.name {
                ConnectionSettingsForm(editor: editor, instance: instance)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: editorID) {
            let newEditor = ConnectionSettingsEditor(
                settings: state.connectionSettings(for: instance),
                instanceName: instance.name,
                projectID: state.selectedProjectID
            )
            newEditor.refreshPasswordStatus(using: state, instance: instance)
            editor = newEditor
        }
    }
}

private struct ConnectionSettingsForm: View {
    @Environment(AppState.self) private var state
    @Bindable var editor: ConnectionSettingsEditor
    let instance: ComputeInstance

    private let confirmResetState = State(initialValue: false)
    private var confirmReset: Bool {
        get { confirmResetState.wrappedValue }
        nonmutating set { confirmResetState.wrappedValue = newValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                credentialsSection
                connectionSection
                displaySection
                resourcesSection
            }
            .formStyle(.grouped)

            Divider()
            footer
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .confirmationDialog(
            String(localized: "Скинути налаштування \(instance.name) до типових?"),
            isPresented: confirmResetState.projectedValue
        ) {
            Button(String(localized: "Скинути й видалити пароль"), role: .destructive) {
                editor.resetToDefaults(using: state, instance: instance)
            }
        } message: {
            Text(String(localized: "Буде також видалено пароль поточного користувача з Keychain."))
        }
    }

    // MARK: Секції

    private var credentialsSection: some View {
        Section {
            TextField(String(localized: "Користувач"), text: $editor.draft.username, prompt: Text("Administrator"))
                .onChange(of: editor.draft.username) { _, _ in
                    editor.refreshPasswordStatus(using: state, instance: instance)
                }
            SecureField(
                String(localized: "Пароль"),
                text: $editor.newPassword,
                prompt: Text(editor.hasStoredPassword ? String(localized: "•••••••• (збережено в Keychain)") : String(localized: "не збережено"))
            )
            TextField(String(localized: "Домен"), text: $editor.draft.domain, prompt: Text(String(localized: "необов'язково")))
            Toggle(String(localized: "Автоматичний вхід"), isOn: $editor.draft.automaticLogon)

            HStack {
                Label(
                    editor.hasStoredPassword ? String(localized: "Пароль зберігається в Keychain") : String(localized: "Пароль не збережено"),
                    systemImage: editor.hasStoredPassword ? "key.fill" : "key"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer()
                if editor.hasStoredPassword {
                    Button(String(localized: "Видалити пароль"), role: .destructive) {
                        editor.deletePassword(using: state, instance: instance)
                    }
                    .controlSize(.small)
                    .hoverLift()
                }
            }
        } header: {
            Text(String(localized: "Облікові дані Windows"))
        } footer: {
            Text(credentialsFooter)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var credentialsFooter: String {
        switch editor.draft.backend {
        case .windowsApp:
            return String(localized: "Windows App: підставляється тільки ім'я користувача, пароль вводиться у вікні Windows App (macOS не дозволяє передати його через .rdp).")
        case .freeRDP:
            return String(localized: "FreeRDP: пароль береться з Keychain для автоматичного входу. Якщо його не збережено, IAP Connect запитає логін і пароль перед підключенням.")
        }
    }

    private var connectionSection: some View {
        Section(String(localized: "Підключення")) {
            Picker(String(localized: "RDP-клієнт"), selection: $editor.draft.backend) {
                ForEach(ConnectionSettings.Backend.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if editor.draft.backend == .freeRDP {
                FreeRDPStatusView()
            } else if !WindowsAppLauncher.isInstalled {
                Label(String(localized: "Windows App не встановлено — встановіть з App Store."), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            numberField(String(localized: "Порт сервера"), value: $editor.draft.serverPort, range: ConnectionSettings.portRange)
            numberField(String(localized: "Таймаут підключення, с"), value: $editor.draft.connectionTimeout, range: ConnectionSettings.timeoutRange)
            Toggle(String(localized: "Автоперепідключення тунелю"), isOn: $editor.draft.autoReconnectTunnel)
            Toggle("Network Level Authentication (NLA)", isOn: $editor.draft.networkLevelAuthentication)
        }
    }

    private var displaySection: some View {
        Section(String(localized: "Екран")) {
            Picker(String(localized: "Роздільність"), selection: $editor.draft.displayMode) {
                ForEach(ConnectionSettings.DisplayMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if editor.draft.displayMode == .fixed {
                HStack {
                    numberField(String(localized: "Ширина"), value: $editor.draft.desktopWidth, range: ConnectionSettings.widthRange)
                    Text("×")
                    numberField(String(localized: "Висота"), value: $editor.draft.desktopHeight, range: ConnectionSettings.heightRange)
                }
            }
            Picker(String(localized: "Глибина кольору"), selection: $editor.draft.colorDepth) {
                ForEach(ConnectionSettings.ColorDepth.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker(String(localized: "Панель підключення"), selection: $editor.draft.connectionBar) {
                ForEach(ConnectionSettings.ConnectionBar.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }
    }

    private var resourcesSection: some View {
        Section(String(localized: "Локальні ресурси")) {
            Picker(String(localized: "Звук"), selection: $editor.draft.audioPlayback) {
                ForEach(ConnectionSettings.AudioPlayback.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Toggle(String(localized: "Передавати мікрофон"), isOn: $editor.draft.redirectMicrophone)
            Toggle(String(localized: "Спільний буфер обміну"), isOn: $editor.draft.redirectClipboard)
            Toggle(String(localized: "Передавати папку"), isOn: $editor.draft.redirectDrive)
            if editor.draft.redirectDrive {
                HStack {
                    Text(editor.draft.drivePath.isEmpty ? String(localized: "Папку не обрано") : editor.draft.drivePath)
                        .foregroundStyle(editor.draft.drivePath.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(String(localized: "Обрати…"), action: chooseFolder)
                        .hoverLift()
                }
            }
            Toggle(String(localized: "Принтери"), isOn: $editor.draft.redirectPrinters)
            Picker(String(localized: "Поєднання клавіш Windows"), selection: $editor.draft.windowsShortcuts) {
                ForEach(ConnectionSettings.WindowsShortcuts.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }
    }

    // MARK: Нижня панель

    private var footer: some View {
        HStack {
            Button(String(localized: "Скинути до типових…")) { confirmReset = true }
                .hoverLift()
            Spacer()
            let errors = editor.draft.validationErrors
            if !errors.isEmpty {
                Label(errors.first ?? "", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
            Button(String(localized: "Скасувати")) { editor.revert(using: state, instance: instance) }
                .hoverLift()
                .disabled(!editor.isDirty)
            Button(String(localized: "Зберегти")) { editor.save(using: state, instance: instance) }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .hoverLift()
                .disabled(!editor.isDirty || !errors.isEmpty)
        }
    }

    // MARK: Допоміжне

    private func numberField(_ title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        TextField(title, value: value, format: .number.grouping(.never))
            .multilineTextAlignment(.trailing)
            .foregroundStyle(range.contains(value.wrappedValue) ? .primary : Color.red)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Оберіть папку, яка буде доступна на сервері")
        if panel.runModal() == .OK, let url = panel.url {
            editor.draft.drivePath = url.path
        }
    }
}

/// Стан FreeRDP: шлях до бінарника або підказка, як встановити.
struct FreeRDPStatusView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if let url = state.freeRDPExecutable {
            Label(url.path, systemImage: "checkmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        } else {
            HStack {
                Label(String(localized: "FreeRDP не встановлено"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(FreeRDPLocator.installHint)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                Spacer()
                Button(String(localized: "Скопіювати команду")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(FreeRDPLocator.installHint, forType: .string)
                }
                .controlSize(.small)
                .hoverLift()
            }
            .font(.caption)
        }
    }
}

// MARK: - Назви значень

extension ConnectionSettings.Backend {
    var title: String {
        switch self {
        case .windowsApp: return "Windows App (Microsoft)"
        case .freeRDP: return String(localized: "FreeRDP (автовхід)")
        }
    }
}

extension ConnectionSettings.DisplayMode {
    var title: String {
        switch self {
        case .fullScreen: return String(localized: "На весь екран")
        case .fitWindow: return String(localized: "Підлаштовувати під вікно")
        case .fixed: return String(localized: "Фіксована")
        }
    }
}

extension ConnectionSettings.ColorDepth {
    var title: String { String(localized: "\(rawValue) біт") }
}

extension ConnectionSettings.ConnectionBar {
    var title: String {
        switch self {
        case .show: return String(localized: "Показувати")
        case .autoHide: return String(localized: "Автоматично ховати")
        }
    }
}

extension ConnectionSettings.AudioPlayback {
    var title: String {
        switch self {
        case .local: return String(localized: "На цьому комп'ютері")
        case .remote: return String(localized: "На сервері")
        case .off: return String(localized: "Вимкнено")
        }
    }
}

extension ConnectionSettings.WindowsShortcuts {
    var title: String {
        switch self {
        case .fullScreenOnly: return String(localized: "Тільки на весь екран")
        case .always: return String(localized: "Завжди")
        case .never: return String(localized: "Ніколи")
        }
    }
}
