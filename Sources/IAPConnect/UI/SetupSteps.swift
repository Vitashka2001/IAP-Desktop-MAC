import AppKit
import SwiftUI

/// Крок 1: gcloud і RDP-клієнт. Усе, чого бракує, ставиться однією кнопкою.
struct SoftwareStep: View {
    @Environment(AppState.self) private var state

    private var missing: [SetupComponent] { state.missingComponents }

    var body: some View {
        if case .ready(_, let version) = state.gcloudStatus, missing.isEmpty, !state.installer.isBusy {
            // Усе стоїть — не займаємо місце, потрібне наступним крокам.
            StepNote("Google Cloud CLI \(version) · FreeRDP" + (WindowsAppLauncher.isInstalled ? " · Windows App" : ""))
        } else {
            details
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            problem
            gcloudRow
            freeRDPRow
            windowsAppRow

            if state.installer.isBusy {
                InstallProgressView()
            } else if case .failed(let component, let message) = state.installer.phase {
                InstallFailureView(component: component, message: message)
            } else if !missing.isEmpty {
                installAll
            }
        }
    }

    @ViewBuilder
    private var problem: some View {
        if case .invalidCustomPath(let path) = state.gcloudStatus {
            ProblemText(String(localized: "За вказаним у Налаштуваннях шляхом немає виконуваного gcloud:\n\(path)"))
        } else if case .broken(_, let message) = state.gcloudStatus {
            ProblemText(message)
        }
    }

    private var gcloudRow: some View {
        SoftwareRow(
            icon: "cloud.fill",
            title: "Google Cloud CLI",
            detail: String(localized: "Офіційна утиліта Google (gcloud): вхід в акаунт, список ВМ і тунелі."),
            badge: nil
        ) {
            switch state.gcloudStatus {
            case .ready(_, let version):
                InstalledLabel(text: version)
            case .unknown, .searching:
                ProgressView().controlSize(.small)
            case .notFound, .invalidCustomPath, .broken:
                if missing.contains(.gcloud) { InstallButton(component: .gcloud) }
            }
        }
    }

    private var freeRDPRow: some View {
        SoftwareRow(
            icon: "bolt.fill",
            title: "FreeRDP",
            detail: String(localized: "Найзручніший RDP-клієнт: сам входить у Windows зі збереженим паролем, вікно сервера відкривається одразу."),
            badge: String(localized: "Рекомендовано")
        ) {
            if state.freeRDPExecutable != nil {
                InstalledLabel(text: String(localized: "Встановлено"))
            } else {
                InstallButton(component: .freeRDP)
            }
        }
    }

    private var windowsAppRow: some View {
        SoftwareRow(
            icon: "macwindow",
            title: "Windows App",
            detail: String(localized: "Необов'язкова альтернатива від Microsoft. Пароль доведеться вводити у її вікні."),
            badge: nil
        ) {
            if WindowsAppLauncher.isInstalled {
                InstalledLabel(text: String(localized: "Встановлено"))
            } else {
                Button("App Store…") { NSWorkspace.shared.open(GetStartedView.windowsAppURL) }
                    .hoverLift()
            }
        }
    }

    @ViewBuilder
    private var installAll: some View {
        HStack {
            Button {
                state.install(missing)
            } label: {
                Label(
                    missing.count > 1 ? String(localized: "Встановити все потрібне") : String(localized: "Встановити \(missing[0].title)"),
                    systemImage: "arrow.down.circle.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .hoverLift()
            Spacer()
            if missing.contains(.gcloud) {
                SettingsLink { Text(String(localized: "Вказати шлях…")) }
                    .hoverLift()
                Button(String(localized: "Перевірити знову")) { Task { await state.reloadGCloud() } }
                    .hoverLift()
            }
        }
        if Homebrew.locate() == nil {
            StepNote(HomebrewSetup.method == .package
                ? String(localized: "Програми ставляться через Homebrew, якого на цьому Mac ще немає. IAP Connect завантажить його офіційний інсталятор; пароль адміністратора запитає сама macOS.")
                : String(localized: "Програми ставляться через Homebrew, якого на цьому Mac ще немає. IAP Connect відкриє його офіційний інсталятор у Терміналі; там знадобиться пароль адміністратора."))
        }
        ManualInstall(components: missing)
    }
}

/// Команди для тих, хто хоче встановити все сам.
private struct ManualInstall: View {
    let components: [SetupComponent]

    var body: some View {
        DisclosureGroup(String(localized: "Встановити вручну")) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(components) { CommandBox(command: $0.command) }
                if components.contains(.gcloud) {
                    Button(String(localized: "Інструкція Google…")) { NSWorkspace.shared.open(GetStartedView.gcloudInstallURL) }
                        .buttonStyle(.link)
                }
            }
            .padding(.top, 6)
        }
        .font(.callout)
    }
}

private struct SoftwareRow<Accessory: View>: View {
    let icon: String
    let title: String
    let detail: String
    let badge: String?
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Color.accentColor)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).fontWeight(.medium)
                    if let badge { StatusBadge(text: badge, color: .green) }
                }
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            accessory
        }
    }
}

private struct InstalledLabel: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.callout)
            .foregroundStyle(.green)
            .lineLimit(1)
            .fixedSize()
    }
}

/// «Встановити» для однієї програми; поки вона в черзі — індикатор.
struct InstallButton: View {
    @Environment(AppState.self) private var state
    let component: SetupComponent

    var body: some View {
        if state.installer.isQueued(component) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(state.installer.phase == .installing(component) ? String(localized: "Встановлюю…") : String(localized: "У черзі"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .fixedSize()
        } else {
            Button(String(localized: "Встановити")) { state.install([component]) }
                .hoverLift()
                .help(component.command)
        }
    }
}

/// Хід встановлення: етап, останній рядок brew, скасування.
private struct InstallProgressView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let installer = state.installer
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title(installer.phase)).fontWeight(.medium)
                Spacer()
                if case .waitingForHomebrew = installer.phase {
                    Button(String(localized: "Показати інсталятор")) { installer.reopenHomebrewInstaller() }
                        .hoverLift()
                }
                Button(String(localized: "Скасувати")) { installer.cancel() }
                    .hoverLift()
            }
            if case .downloadingHomebrew(let fraction) = installer.phase {
                ProgressView(value: min(max(fraction, 0), 1))
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            Text(detail(installer))
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func title(_ phase: SetupInstaller.Phase) -> String {
        switch phase {
        case .downloadingHomebrew: return String(localized: "Завантажую інсталятор Homebrew…")
        case .waitingForHomebrew(.package): return String(localized: "Завершіть встановлення Homebrew у вікні інсталятора")
        case .waitingForHomebrew(.terminal): return String(localized: "Завершіть встановлення Homebrew у Терміналі")
        case .installing(let component): return String(localized: "Встановлюю \(component.title)…")
        case .idle, .failed: return String(localized: "Готую встановлення…")
        }
    }

    private func detail(_ installer: SetupInstaller) -> String {
        if case .waitingForHomebrew = installer.phase {
            return String(localized: "Далі все продовжиться само.")
        }
        return installer.output.last ?? String(localized: "Це може тривати кілька хвилин.")
    }
}

private struct InstallFailureView: View {
    @Environment(AppState.self) private var state
    let component: SetupComponent
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProblemText(String(localized: "Не вдалося встановити \(component.title): \(message)"))
            HStack {
                Button(String(localized: "Спробувати ще раз")) { state.installer.retry() }
                    .buttonStyle(.borderedProminent)
                    .hoverLift()
                if !state.installer.output.isEmpty {
                    Button(String(localized: "Скопіювати вивід")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(state.installer.output.joined(separator: "\n"), forType: .string)
                    }
                    .hoverLift()
                }
                Spacer()
                Button(String(localized: "Сховати")) { state.installer.dismissError() }
                    .hoverLift()
            }
            ManualInstall(components: [component])
        }
    }
}

/// Крок 4: логін і пароль Windows для автоматичного входу через FreeRDP.
struct WindowsLoginStep: View {
    @Environment(AppState.self) private var state

    private enum Field: Hashable { case username, password, domain }

    private let instanceIDState = State<ComputeInstance.ID?>(initialValue: nil)
    private let usernameState = State(initialValue: "")
    private let passwordState = State(initialValue: "")
    private let domainState = State(initialValue: "")
    @FocusState private var focus: Field?

    private var instance: ComputeInstance? {
        state.instances.first { $0.id == instanceIDState.wrappedValue }
            ?? state.selectedInstance
            ?? state.defaultInstance
    }

    private var canSave: Bool {
        !usernameState.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty && !passwordState.wrappedValue.isEmpty
    }

    var body: some View {
        if state.activeAccount == nil || state.needsReauth || state.selectedProjectID.isEmpty {
            StepNote(String(localized: "Спершу оберіть проєкт — тут з'являться його ВМ."))
        } else if let instance {
            form(instance)
        } else {
            StepNote(String(localized: "У вибраному проєкті немає ВМ."))
        }
    }

    @ViewBuilder
    private func form(_ instance: ComputeInstance) -> some View {
        StepText(String(localized: "Введіть логін і пароль Windows один раз — далі FreeRDP входитиме сам. Пароль зберігається лише в Keychain цього Mac."))

        Picker(String(localized: "ВМ"), selection: Binding(
            get: { instance.id },
            set: { instanceIDState.wrappedValue = $0 }
        )) {
            ForEach(state.instances) { Text($0.name).tag($0.id) }
        }
        .fixedSize()

        VStack(spacing: 8) {
            CredentialField(icon: "person.fill", isFocused: focus == .username) {
                TextField(String(localized: "Користувач"), text: usernameState.projectedValue, prompt: Text(String(localized: "Користувач, напр. Administrator")))
                    .focused($focus, equals: .username)
                    .onSubmit { focus = .password }
            }
            CredentialField(icon: "key.fill", isFocused: focus == .password) {
                SecureField(
                    String(localized: "Пароль"),
                    text: passwordState.projectedValue,
                    prompt: Text(state.hasSavedLogin(for: instance) ? String(localized: "•••••••• (збережено в Keychain)") : String(localized: "Пароль"))
                )
                .focused($focus, equals: .password)
                .onSubmit { save(instance) }
            }
            CredentialField(icon: "building.2.fill", isFocused: focus == .domain) {
                TextField(String(localized: "Домен"), text: domainState.projectedValue, prompt: Text(String(localized: "Домен (необов'язково)")))
                    .focused($focus, equals: .domain)
                    .onSubmit { save(instance) }
            }
        }
        .task(id: instance.id) {
            let settings = state.connectionSettings(for: instance)
            usernameState.wrappedValue = settings.username
            domainState.wrappedValue = settings.domain
            passwordState.wrappedValue = ""
        }
        .onChange(of: state.settingsRevision) {
            // Вхід зберегли деінде (вкладка налаштувань, вікно входу). Почате введення не чіпаємо.
            guard usernameState.wrappedValue.isEmpty, passwordState.wrappedValue.isEmpty else { return }
            let settings = state.connectionSettings(for: instance)
            usernameState.wrappedValue = settings.username
            domainState.wrappedValue = settings.domain
        }

        HStack(spacing: 10) {
            Button(String(localized: "Зберегти")) { save(instance) }
                .hoverLift()
                .disabled(!canSave)
            Button {
                if canSave { guard save(instance) else { return } }
                state.finishOnboarding()
                state.selectedInstanceID = instance.id
                Task { await state.openRDP(for: instance) }
            } label: {
                Label(
                    canSave ? String(localized: "Зберегти й відкрити RDP") : String(localized: "Відкрити RDP"),
                    systemImage: "play.display"
                )
            }
            .buttonStyle(.borderedProminent)
            .hoverLift()
            .disabled(!(canSave || state.hasSavedLogin(for: instance)) || state.freeRDPExecutable == nil || state.isRDPOpen(for: instance))
            Spacer()
            if state.hasSavedLogin(for: instance) {
                InstalledLabel(text: String(localized: "Автовхід увімкнено"))
            }
        }

        if state.freeRDPExecutable == nil {
            StepNote(String(localized: "Для автовходу потрібен FreeRDP (крок 1). Windows App пароль із Keychain не приймає."))
        }
        StepNote(String(localized: "Не знаєте пароля? У Google Cloud Console відкрийте цю ВМ і натисніть «Set Windows password». Крок можна пропустити — IAP Connect запитає пароль під час підключення."))
    }

    @discardableResult
    private func save(_ instance: ComputeInstance) -> Bool {
        guard canSave else {
            focus = usernameState.wrappedValue.isEmpty ? .username : .password
            return false
        }
        let saved = state.saveLogin(
            username: usernameState.wrappedValue,
            password: passwordState.wrappedValue,
            domain: domainState.wrappedValue,
            for: instance
        )
        if saved { passwordState.wrappedValue = "" }
        return saved
    }
}
