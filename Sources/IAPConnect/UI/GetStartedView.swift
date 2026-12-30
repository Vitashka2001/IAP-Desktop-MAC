import AppKit
import SwiftUI

/// «Початок роботи»: покроковий чекліст усього, що потрібно для першого підключення.
/// Показується замість деталей ВМ, поки щось не налаштовано, і з меню «Довідка».
struct GetStartedView: View {
    @Environment(AppState.self) private var state

    // Атрибут @State у SDK macOS 27 — макрос, якого немає в Command Line Tools; див. README.
    private let projectIDState = State(initialValue: "")

    static let gcloudInstallURL = URL(string: "https://cloud.google.com/sdk/docs/install")!
    static let windowsAppURL = URL(string: "macappstore://apps.apple.com/app/id1295203466")!
    static let iapDocsURL = URL(string: "https://cloud.google.com/iap/docs/using-tcp-forwarding")!

    var body: some View {
        // Перечитати стан Windows App / FreeRDP після повернення в програму.
        let _ = state.environmentRevision
        ScrollViewReader { scroll in
            ScrollView { steps }
                .onChange(of: loginStatus) { _, status in
                    // Попередні кроки готові — показати форму входу, навіть якщо вікно невисоке.
                    guard status == .active else { return }
                    withAnimation { scroll.scrollTo(Self.loginStepID, anchor: .bottom) }
                }
        }
    }

    private static let loginStepID = "login"

    private var steps: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            StepCard(number: 1, title: String(localized: "Встановіть потрібні програми"), status: softwareStatus) {
                SoftwareStep()
            }
            StepCard(number: 2, title: String(localized: "Увійдіть в акаунт Google"), status: accountStatus) {
                accountStep
            }
            StepCard(number: 3, title: String(localized: "Оберіть проєкт Google Cloud"), status: projectStatus) {
                projectStep
            }
            StepCard(number: 4, title: String(localized: "Збережіть вхід у Windows"), status: loginStatus) {
                WindowsLoginStep()
            }
            .id(Self.loginStepID)
            if state.isOnboarding, projectStatus == .done {
                finishRow
            }
            requirements
        }
        .padding(28)
        .frame(maxWidth: 700, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Заголовок

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "Початок роботи"))
                .font(.largeTitle.bold())
            if state.isSetupComplete, loginStatus == .active, state.freeRDPExecutable != nil {
                Text(String(localized: "Майже готово: збережіть логін і пароль Windows, щоб підключатися одним натисканням."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if state.isSetupComplete {
                Label(String(localized: "Усе готово. Оберіть ВМ ліворуч і натисніть «Відкрити RDP»."), systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                    .font(.headline)
            } else {
                Text(String(localized: "Чотири кроки, щоб підключитися до Windows-ВМ у Google Cloud через Identity-Aware Proxy. Зроблені кроки позначаються автоматично."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 6)
    }

    private var finishRow: some View {
        HStack {
            StepNote(String(localized: "Повернутися сюди можна кнопкою «Початок роботи» внизу бічної панелі."))
            Spacer()
            Button(String(localized: "Перейти до ВМ")) { state.finishOnboarding() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .hoverLift()
        }
    }

    // MARK: - 1. Програми

    private var softwareStatus: StepStatus {
        if case .failed = state.installer.phase { return .problem }
        switch state.gcloudStatus {
        case .invalidCustomPath, .broken: return .problem
        case .ready: return state.hasRDPClient ? .done : .active
        default: return .active
        }
    }

    // MARK: - 2. Акаунт

    private var accountStatus: StepStatus {
        guard state.gcloudStatus.isReady else { return .locked }
        if state.needsReauth { return .problem }
        return state.activeAccount == nil ? .active : .done
    }

    @ViewBuilder
    private var accountStep: some View {
        if !state.gcloudStatus.isReady {
            StepNote(String(localized: "Спершу встановіть gcloud."))
        } else if state.isLoggingIn {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(String(localized: "Завершіть вхід у браузері…")).foregroundStyle(.secondary)
                Spacer()
                Button(String(localized: "Скасувати")) { state.cancelLogin() }
                    .hoverLift()
            }
        } else if state.needsReauth {
            ProblemText(String(localized: "Термін дії входу минув (так буває через політику сесій Google Workspace, зміну пароля або відкликаний доступ). Увійдіть знову."))
            Button(String(localized: "Увійти знову")) { state.login() }
                .buttonStyle(.borderedProminent)
                .hoverLift()
        } else if let account = state.activeAccount {
            StepNote(String(localized: "Ви увійшли як \(account)"))
        } else {
            StepText(String(localized: "Відкриється браузер зі сторінкою входу Google. Увійдіть акаунтом, який має доступ до проєкту з потрібними ВМ, і дозвольте доступ для Google Cloud SDK."))
            Button(String(localized: "Увійти через браузер")) { state.login() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .hoverLift()
        }
    }

    // MARK: - 3. Проєкт

    private var projectStatus: StepStatus {
        guard state.activeAccount != nil, !state.needsReauth else { return .locked }
        if state.selectedProjectID.isEmpty { return .active }
        if state.instancesError != nil { return .problem }
        return state.isLoadingInstances ? .active : .done
    }

    @ViewBuilder
    private var projectStep: some View {
        if state.activeAccount == nil || state.needsReauth {
            StepNote(String(localized: "Спершу увійдіть в акаунт Google."))
        } else if !state.selectedProjectID.isEmpty, let error = state.instancesError {
            ProblemText(error)
            StepText(String(localized: "Перевірте ID проєкту й те, що вашому акаунту в ньому видано роль Compute Viewer (roles/compute.viewer)."))
            projectPicker
        } else if !state.selectedProjectID.isEmpty, state.isLoadingInstances {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(String(localized: "Завантажую список ВМ…")).foregroundStyle(.secondary)
            }
        } else if !state.selectedProjectID.isEmpty {
            StepNote(String(localized: "\(state.selectedProjectID) · ВМ: \(state.instances.count)"))
        } else {
            StepText(String(localized: "Оберіть проєкт зі списку або введіть його ID — так, як він записаний у Google Cloud Console (наприклад, my-project-123456)."))
            projectPicker
        }
    }

    private var projectPicker: some View {
        HStack(spacing: 10) {
            if !state.projects.isEmpty {
                Menu(String(localized: "Обрати проєкт")) {
                    ForEach(state.projects) { project in
                        Button(project.displayName) {
                            Task { await state.selectProject(project.projectId) }
                        }
                    }
                }
                .fixedSize()
            }
            TextField(String(localized: "ID проєкту"), text: projectIDState.projectedValue, prompt: Text(String(localized: "ID проєкту")))
                .textFieldStyle(.roundedBorder)
                .onSubmit(selectTypedProject)
            Button(String(localized: "Обрати"), action: selectTypedProject)
                .disabled(projectIDState.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
                .hoverLift()
        }
    }

    private func selectTypedProject() {
        let id = projectIDState.wrappedValue
        Task { await state.selectProject(id) }
    }

    // MARK: - 4. Вхід у Windows

    private var loginStatus: StepStatus {
        guard projectStatus == .done, !state.instances.isEmpty else { return .locked }
        return state.instances.contains(where: state.hasSavedLogin) ? .done : .active
    }

    // MARK: - Вимоги до GCP

    private var requirements: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(String(localized: "Що має бути налаштовано в Google Cloud"), systemImage: "building.columns")
                .font(.headline)
            Text(String(localized: "Це робить адміністратор проєкту один раз. Якщо тунель не відкривається з помилкою доступу — перевірте ці пункти."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                RequirementRow(String(localized: "Роль IAP-secured Tunnel User (roles/iap.tunnelResourceAccessor) для вашого акаунта."))
                RequirementRow(String(localized: "Роль Compute Viewer (roles/compute.viewer) — щоб бачити список ВМ."))
                RequirementRow(String(localized: "Правило файрволу VPC: дозволити TCP 3389 з діапазону 35.235.240.0/20 (адреси IAP)."))
                RequirementRow(String(localized: "Зовнішня IP-адреса ВМ не потрібна."))
            }
            Button(String(localized: "Документація IAP TCP forwarding…")) { NSWorkspace.shared.open(Self.iapDocsURL) }
                .buttonStyle(.link)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.top, 6)
    }
}

// MARK: - Складові

enum StepStatus {
    case done, active, problem, locked
}

private struct StepCard<Content: View>: View {
    let number: Int
    let title: String
    let status: StepStatus
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            badge
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(status == .locked ? .secondary : .primary)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(borderColor, lineWidth: status == .problem || status == .active ? 1.5 : 1)
        }
    }

    private var borderColor: Color {
        switch status {
        case .problem: return .orange.opacity(0.8)
        case .active: return .accentColor.opacity(0.6)
        default: return Color(nsColor: .separatorColor)
        }
    }

    @ViewBuilder
    private var badge: some View {
        ZStack {
            Circle().fill(badgeFill)
            switch status {
            case .done:
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
            case .problem:
                Image(systemName: "exclamationmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
            case .active:
                Text("\(number)").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
            case .locked:
                Text("\(number)").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 26, height: 26)
    }

    private var badgeFill: Color {
        switch status {
        case .done: return .green
        case .problem: return .orange
        case .active: return .accentColor
        case .locked: return Color.secondary.opacity(0.2)
        }
    }
}

struct StepText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).fixedSize(horizontal: false, vertical: true)
    }
}

struct StepNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct ProblemText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Label {
            Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.callout)
    }
}

private struct RequirementRow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "checkmark.circle").foregroundStyle(.secondary).font(.caption)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Команда для Терміналу з кнопкою копіювання.
struct CommandBox: View {
    let command: String
    private let copiedState = State(initialValue: false)

    var body: some View {
        HStack {
            Text(command)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copiedState.wrappedValue = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copiedState.wrappedValue = false
                }
            } label: {
                Image(systemName: copiedState.wrappedValue ? "checkmark" : "doc.on.doc")
                    .frame(width: 16)
            }
            .buttonStyle(.plain)
            .hoverHighlight()
            .help(String(localized: "Скопіювати команду"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// Помітна смуга вгорі вікна, коли вхід gcloud прострочено.
struct ReauthBanner: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Потрібно увійти в Google знову"))
                    .font(.headline)
                Text(String(localized: "Термін дії входу минув. Нові тунелі не відкриються, а вже відкриті RDP-сесії можуть обірватися."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if state.isLoggingIn {
                ProgressView().controlSize(.small)
                Button(String(localized: "Скасувати")) { state.cancelLogin() }
                    .hoverLift()
            } else {
                Button(String(localized: "Увійти знову")) { state.login() }
                    .buttonStyle(.borderedProminent)
                    .hoverLift()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.14))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.orange.opacity(0.35)).frame(height: 1)
        }
    }
}
