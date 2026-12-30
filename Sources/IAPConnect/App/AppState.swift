import AppKit
import Foundation
import Observation
import SwiftUI

/// Центральний стан програми: gcloud, акаунт, проєкти, ВМ, тунелі, лог.
@MainActor
@Observable
final class AppState {
    static let shared = AppState()

    enum GCloudStatus: Equatable {
        case unknown
        case searching
        case ready(path: String, version: String)
        case notFound
        case invalidCustomPath(String)
        case broken(path: String, message: String)

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    // gcloud
    private(set) var gcloudStatus: GCloudStatus = .unknown
    private(set) var client: GCloudClient?

    // Акаунт
    private(set) var accounts: [GCloudAccount] = []
    private(set) var isLoggingIn = false
    var activeAccount: String? { accounts.first(where: \.isActive)?.account }

    // Проєкти
    private(set) var projects: [GCloudProject] = []
    private(set) var projectsError: String?
    private(set) var selectedProjectID = ""

    // ВМ
    private(set) var instances: [ComputeInstance] = []
    private(set) var isLoadingInstances = false
    private(set) var instancesError: String?
    var selectedInstanceID: ComputeInstance.ID?
    /// Рядок пошуку в бічній панелі.
    var instanceFilter = ""
    /// Збільшується, коли треба поставити курсор у поле пошуку (⌘F).
    private(set) var searchFocusRequest = 0

    func focusSearch() {
        if !isSidebarVisible { toggleSidebar() }
        searchFocusRequest += 1
    }

    /// Видимість бічної панелі.
    private(set) var isSidebarVisible = true

    func toggleSidebar() {
        withAnimation(.smooth(duration: 0.28)) {
            isSidebarVisible.toggle()
        }
    }

    var filteredInstances: [ComputeInstance] {
        let query = instanceFilter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return instances }
        return instances.filter {
            $0.name.lowercased().contains(query)
                || $0.zone.lowercased().contains(query)
                || $0.osDescription.lowercased().contains(query)
                || ($0.internalIP ?? "").contains(query)
        }
    }

    var selectedInstance: ComputeInstance? {
        instances.first { $0.id == selectedInstanceID }
    }

    let log = EventLog.application()
    let tunnels: TunnelManager
    let freeRDPSessions: FreeRDPSessions
    let connectionStore: ConnectionSettingsStore
    let keychain: KeychainStore
    /// Установлення gcloud і FreeRDP з «Початку роботи».
    let installer: SetupInstaller

    private(set) var preferences = AppPreferences()

    /// ВМ, для яких натиснуто «Відкрити RDP», і яким клієнтом.
    private(set) var rdpSessions: [InstanceKey: ConnectionSettings.Backend] = [:]
    /// Остання помилка RDP-клієнта для ВМ (показується в панелі тунелю).
    private(set) var rdpErrors: [InstanceKey: String] = [:]
    /// gcloud повідомив, що термін дії входу минув (політика організації, зміна пароля тощо).
    private(set) var needsReauth = false
    /// Коли востаннє перевіряли, що вхід gcloud дійсний.
    private(set) var lastAuthCheck: Date?
    /// Збільшується, коли програма повертається на передній план: щоб «Початок роботи» перевірив,
    /// чи не встановили тим часом Windows App або FreeRDP.
    private(set) var environmentRevision = 0
    /// Поточний запит облікових даних (показується як аркуш у головному вікні).
    private(set) var credentialsRequest: CredentialsRequest?
    /// Збільшується після кожного збереження налаштувань — щоб відкрита вкладка налаштувань перечитала їх.
    private(set) var settingsRevision = 0

    @ObservationIgnored private let preferencesStore: JSONFileStore<AppPreferences>?
    @ObservationIgnored private var loginTask: Task<Void, Never>?
    @ObservationIgnored private var didBootstrap = false
    @ObservationIgnored private var instancesLoadToken = 0
    @ObservationIgnored private var credentialsContinuation: CheckedContinuation<CredentialsResponse?, Never>?
    @ObservationIgnored private var authMonitorTask: Task<Void, Never>?
    @ObservationIgnored private var isCheckingAuth = false

    /// Як часто перевіряти вхід у фоні. Токен доступу живе годину, gcloud оновлює його сам;
    /// перевірка ловить випадки, коли оновити вже не можна (політика сесій Google Workspace,
    /// зміна пароля, відкликаний доступ).
    static let authCheckInterval: Duration = .seconds(10 * 60)
    /// Повернення на передній план перевіряє вхід не частіше, ніж раз на цей проміжок.
    static let authCheckOnActivateInterval: TimeInterval = 2 * 60

    init(keychain: KeychainStore = .default) {
        tunnels = TunnelManager(log: log)
        freeRDPSessions = FreeRDPSessions(log: log)
        self.keychain = DemoMode.isActive ? .inMemory() : keychain
        installer = SetupInstaller(log: log, actions: .init(isInstalled: { _ in false }, didInstall: { _ in }))
        preferencesStore = try? JSONFileStore<AppPreferences>(fileName: "preferences.json")

        connectionStore = Self.makeConnectionStore(log: log)
        tunnels.onAuthProblem = { [weak self] message in
            self?.noteAuthProblem(message)
        }
        freeRDPSessions.onSessionEnded = { [weak self] key, outcome in
            self?.freeRDPSessionEnded(key, outcome: outcome)
        }
        do {
            preferences = DemoMode.isActive ? AppPreferences() : try preferencesStore?.load() ?? AppPreferences()
        } catch {
            log.warning(String(localized: "Не вдалося прочитати preferences.json: \(error.localizedDescription)"))
        }
        preferences.onboardingFinished = DemoMode.isActive
            ? DemoMode.onboardingFinished
            : !preferences.needsOnboarding(hasSavedConnections: !connectionStore.contents.instances.isEmpty)
        installer.actions = .init(
            isInstalled: { [weak self] in self?.isInstalled($0) ?? false },
            didInstall: { [weak self] in self?.didInstall($0) }
        )
    }

    // MARK: - Початок роботи

    /// Новий користувач ще не пройшов «Початок роботи».
    var isOnboarding: Bool { preferences.onboardingFinished == false }

    /// Перейти до списку ВМ; далі «Початок роботи» — лише з меню «Довідка» або футера.
    func finishOnboarding() {
        guard isOnboarding else { return }
        preferences.onboardingFinished = true
        savePreferences()
        selectDefaultInstance()
    }

    private func selectDefaultInstance() {
        guard selectedInstanceID == nil else { return }
        selectedInstanceID = defaultInstance?.id
    }

    /// Перша Windows-ВМ (або просто перша).
    var defaultInstance: ComputeInstance? {
        instances.first(where: \.isWindows) ?? instances.first
    }

    /// Чого бракує для підключення. FreeRDP — рекомендований клієнт, тож пропонуємо його,
    /// навіть якщо вже є Windows App.
    var missingComponents: [SetupComponent] {
        _ = environmentRevision
        var missing: [SetupComponent] = []
        switch gcloudStatus {
        case .notFound, .invalidCustomPath: missing.append(.gcloud)
        case .broken where !isInstalled(.gcloud): missing.append(.gcloud)
        default: break
        }
        if freeRDPExecutable == nil { missing.append(.freeRDP) }
        return missing
    }

    func install(_ components: [SetupComponent]) {
        // Хибний власний шлях, а сама програма вже стоїть у типовому місці — досить скинути шлях.
        let alreadyThere = components.filter(isInstalled)
        alreadyThere.forEach(didInstall)
        installer.install(components.filter { !alreadyThere.contains($0) })
    }

    /// Чи є програма там, де її ставить Homebrew (власні шляхи з Налаштувань не враховуються).
    private func isInstalled(_ component: SetupComponent) -> Bool {
        switch component {
        case .gcloud:
            if let demo = DemoMode.gcloudPath { return FileManager.default.isExecutableFile(atPath: demo) }
            if gcloudStatus.isReady { return true }
            guard case .found(let url) = GCloudLocator.locate(customPath: nil) else { return false }
            // Непрацездатний gcloud з ~/google-cloud-sdk не заважає поставити новий через Homebrew.
            if case .broken(let path, _) = gcloudStatus { return url.path != path }
            return true
        case .freeRDP:
            return FreeRDPLocator.locate(customPath: nil) != nil
        }
    }

    private func didInstall(_ component: SetupComponent) {
        switch component {
        case .gcloud:
            // Власний шлях, через який gcloud не знаходився, більше не потрібен.
            if !gcloudStatus.isReady, preferences.gcloudPath != nil {
                preferences.gcloudPath = nil
                savePreferences()
            }
            Task { await reloadGCloud() }
        case .freeRDP:
            if freeRDPExecutable == nil { setCustomFreeRDPPath(nil) }
            // Типовий клієнт для ВМ без збережених налаштувань змінився.
            settingsRevision += 1
        }
        environmentRevision += 1
    }

    // MARK: - Запуск

    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true
        observeWindowsApp()
        observeActivation()
        log.info(String(localized: "IAP Connect \(Self.appVersion) запущено"))
        await cleanUpOrphanTunnels()
        await reloadGCloud()
        startAuthMonitor()
    }

    /// Пошук gcloud → перевірка → акаунти → проєкти → ВМ.
    func reloadGCloud() async {
        gcloudStatus = .searching
        client = nil

        switch locateGCloud() {
        case .notFound:
            gcloudStatus = .notFound
            log.error(String(localized: "gcloud не знайдено — його можна встановити в «Початку роботи»"))
            return
        case .invalidCustomPath(let path):
            gcloudStatus = .invalidCustomPath(path)
            log.error(String(localized: "За вказаним шляхом немає gcloud: \(path)"))
            return
        case .found(let url):
            let candidate = GCloudClient(executable: url)
            do {
                let version = try await candidate.version()
                client = candidate
                let shownPath = DemoMode.isActive ? DemoMode.shownGCloudPath : url.path
                gcloudStatus = .ready(path: shownPath, version: version)
                log.info("gcloud \(version): \(shownPath)")
            } catch {
                gcloudStatus = .broken(path: url.path, message: error.localizedDescription)
                log.error(String(localized: "gcloud не працює (\(url.path)): \(error.localizedDescription)"))
                return
            }
        }

        await refreshAccounts()
        Task { await checkAuth() }
        await loadProjects()

        if selectedProjectID.isEmpty {
            let initial: String?
            if let last = preferences.lastProjectID, !last.isEmpty {
                initial = last
            } else {
                initial = await client?.configuredProject()
            }
            if let initial {
                await selectProject(initial)
            }
        } else {
            await refreshInstances()
        }
    }

    private func locateGCloud() -> GCloudLocator.Result {
        guard let demo = DemoMode.gcloudPath else { return GCloudLocator.locate(customPath: preferences.gcloudPath) }
        let result = GCloudLocator.locate(customPath: demo)
        if case .invalidCustomPath = result { return .notFound }
        return result
    }

    /// Сторінка з описом змін цієї версії.
    static var releaseNotesURL: URL {
        let releases = "https://github.com/Vitashka2001/IAP-Desktop-MAC/releases"
        return URL(string: appVersion == "dev" ? releases : "\(releases)/tag/v\(appVersion)")!
    }

    static var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
    }

    /// Прибирає тунелі, що лишилися після аварійного завершення попереднього запуску.
    private func cleanUpOrphanTunnels() async {
        let orphans = await OrphanTunnels.find()
        guard !orphans.isEmpty else { return }
        let description = orphans
            .map { "\($0.instance ?? "?"):\($0.port.map(String.init) ?? "?") (PID \($0.pid))" }
            .joined(separator: ", ")
        log.warning(String(localized: "Знайдено тунелі після аварійного завершення — закриваю: \(description)"))
        OrphanTunnels.terminate(orphans)
    }

    func setCustomGCloudPath(_ path: String?) async {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        preferences.gcloudPath = (trimmed?.isEmpty ?? true) ? nil : trimmed
        savePreferences()
        await reloadGCloud()
    }

    // MARK: - Акаунт

    func refreshAccounts() async {
        guard let client else { return }
        do {
            accounts = try await client.accounts()
            if let active = activeAccount {
                log.info(String(localized: "Активний акаунт: \(active)"))
            } else {
                log.warning(String(localized: "Немає активного акаунта gcloud — натисніть «Увійти»"))
            }
        } catch {
            accounts = []
            log.error("gcloud auth list: \(error.localizedDescription)")
        }
    }

    func login() {
        guard let client, !isLoggingIn else { return }
        isLoggingIn = true
        log.info(String(localized: "Запускаю gcloud auth login — завершіть вхід у браузері"))
        loginTask = Task {
            defer {
                isLoggingIn = false
                loginTask = nil
            }
            do {
                try await client.login()
                setNeedsReauth(false)
                lastAuthCheck = Date()
                log.success(String(localized: "Вхід виконано"))
                await refreshAccounts()
                await loadProjects()
                await refreshInstances()
            } catch is CancellationError {
                log.warning(String(localized: "Вхід скасовано"))
            } catch {
                log.error("gcloud auth login: \(error.localizedDescription)")
            }
        }
    }

    /// Помилка означає прострочений вхід gcloud — показати кнопку повторного входу.
    func noteAuthProblem(_ message: String) {
        if GCloudErrorParser.isAuthExpired(message) {
            setNeedsReauth(true)
        }
    }

    private func setNeedsReauth(_ value: Bool) {
        guard value != needsReauth else { return }
        needsReauth = value
        if value {
            log.warning(String(localized: "Термін дії входу Google минув — натисніть «Увійти знову». Нові підключення не відкриються до повторного входу."))
            // Підстрибування іконки в Dock, якщо програма у фоні (без дозволу на сповіщення).
            NSApp.requestUserAttention(.informationalRequest)
        }
    }

    /// Чи дійсний ще вхід gcloud. Помилка мережі не вважається простроченим входом.
    func checkAuth() async {
        guard let client, activeAccount != nil, !isCheckingAuth, !isLoggingIn else { return }
        isCheckingAuth = true
        defer { isCheckingAuth = false }
        do {
            try await client.checkAuth()
            lastAuthCheck = Date()
            setNeedsReauth(false)
        } catch {
            lastAuthCheck = Date()
            noteAuthProblem(error.localizedDescription)
        }
    }

    private func startAuthMonitor() {
        authMonitorTask?.cancel()
        authMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.authCheckInterval)
                guard !Task.isCancelled else { return }
                await self?.checkAuth()
            }
        }
    }

    private func observeActivation() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                AppState.shared.applicationDidBecomeActive()
            }
        }
    }

    private func applicationDidBecomeActive() {
        environmentRevision += 1
        let stale = lastAuthCheck.map { Date().timeIntervalSince($0) > Self.authCheckOnActivateInterval } ?? true
        if stale {
            Task { await checkAuth() }
        }
    }

    func cancelLogin() {
        loginTask?.cancel()
    }

    func switchAccount(to account: String) async {
        guard let client else { return }
        do {
            try await client.setActiveAccount(account)
            log.info(String(localized: "Перемкнуто на акаунт \(account)"))
            setNeedsReauth(false)
            await refreshAccounts()
            Task { await checkAuth() }
            await loadProjects()
            await refreshInstances()
        } catch {
            log.error(String(localized: "Не вдалося перемкнути акаунт: \(error.localizedDescription)"))
        }
    }

    // MARK: - Проєкти та ВМ

    func loadProjects() async {
        guard let client, activeAccount != nil else { return }
        do {
            projects = try await client.projects()
            projectsError = nil
        } catch {
            projects = []
            projectsError = error.localizedDescription
            noteAuthProblem(error.localizedDescription)
            log.warning(String(localized: "Не вдалося отримати список проєктів (можна ввести ID вручну): \(error.localizedDescription)"))
        }
    }

    func selectProject(_ projectID: String) async {
        let trimmed = projectID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != selectedProjectID else { return }
        selectedProjectID = trimmed
        instances = []
        selectedInstanceID = nil
        preferences.lastProjectID = trimmed
        savePreferences()
        await refreshInstances()
    }

    func refreshInstances() async {
        // Без акаунта gcloud однаково відмовить; «Початок роботи» підкаже, що спершу треба увійти.
        guard let client, !selectedProjectID.isEmpty, activeAccount != nil else { return }
        instancesLoadToken += 1
        let token = instancesLoadToken
        isLoadingInstances = true
        defer {
            if token == instancesLoadToken { isLoadingInstances = false }
        }

        let project = selectedProjectID
        do {
            let list = try await client.instances(project: project)
            // Відповідь застаріла: тим часом обрали інший проєкт або запустили нове оновлення.
            guard token == instancesLoadToken, project == selectedProjectID else { return }
            instances = list
            instancesError = nil
            if let selected = selectedInstanceID, !list.contains(where: { $0.id == selected }) {
                selectedInstanceID = nil
            }
            // Під час «Початку роботи» ВМ обирає користувач, інакше її деталі сховали б решту кроків.
            if !isOnboarding { selectDefaultInstance() }
            log.info(String(localized: "Проєкт \(project): ВМ — \(list.count)"))
        } catch {
            guard token == instancesLoadToken, project == selectedProjectID else { return }
            instancesError = error.localizedDescription
            noteAuthProblem(error.localizedDescription)
            log.error("gcloud compute instances list: \(error.localizedDescription)")
        }
    }

    // MARK: - Тунелі та RDP

    func tunnel(for instance: ComputeInstance) -> IAPTunnel? {
        tunnels.tunnel(for: instance.key(project: selectedProjectID))
    }

    func connectionSettings(for instance: ComputeInstance) -> ConnectionSettings {
        connectionSettings(for: instance.key(project: selectedProjectID))
    }

    func connectionSettings(for key: InstanceKey) -> ConnectionSettings {
        connectionStore.settings(project: key.project, instance: key.name, default: defaultConnectionSettings)
    }

    /// Для ВМ без збережених налаштувань: FreeRDP, якщо він є або не встановлено жодного клієнта.
    private var defaultConnectionSettings: ConnectionSettings {
        _ = environmentRevision
        var settings = ConnectionSettings()
        settings.backend = .preferred(
            freeRDPInstalled: freeRDPExecutable != nil,
            windowsAppInstalled: WindowsAppLauncher.isInstalled
        )
        return settings
    }

    @discardableResult
    func openTunnel(for instance: ComputeInstance) -> IAPTunnel? {
        guard let client else {
            log.error(String(localized: "gcloud не готовий"))
            return nil
        }
        if instance.status != .running {
            log.warning(String(localized: "[\(instance.name)] ВМ має статус \(instance.rawStatus) — тунель, найімовірніше, не відкриється"))
        }
        let key = instance.key(project: selectedProjectID)
        if tunnels.tunnel(for: key)?.state.isActive != true {
            // Новий тунель: позначка RDP від попереднього (впалого) тунелю вже недійсна.
            rdpSessions[key] = nil
        }
        do {
            return try tunnels.open(
                key: key,
                gcloud: client,
                settings: connectionSettings(for: instance)
            )
        } catch {
            log.error("[\(instance.name)] \(error.localizedDescription)")
            return nil
        }
    }

    /// Чи відкрито RDP для ВМ (тоді головна кнопка — «Закрити RDP»).
    func isRDPOpen(_ key: InstanceKey) -> Bool {
        rdpSessions[key] != nil && (tunnels.tunnel(for: key)?.state.isActive ?? false)
    }

    func isRDPOpen(for instance: ComputeInstance) -> Bool {
        isRDPOpen(instance.key(project: selectedProjectID))
    }

    /// Закриває підключення до ВМ: якщо відкрито RDP — разом із клієнтом, інакше тільки тунель.
    func closeConnection(_ key: InstanceKey) {
        if isRDPOpen(key) {
            closeRDP(key)
        } else {
            rdpSessions[key] = nil
            tunnels.close(key)
        }
    }

    func closeConnection(for instance: ComputeInstance) {
        closeConnection(instance.key(project: selectedProjectID))
    }

    /// «Закрити тунель»: зупиняє тільки тунель, RDP-клієнт не чіпає (його сесія розірветься).
    func closeTunnelOnly(for instance: ComputeInstance) {
        let key = instance.key(project: selectedProjectID)
        rdpSessions[key] = nil
        if credentialsRequest?.key == key {
            completeCredentials(nil)
        }
        tunnels.close(key)
    }

    func dismissRDPError(for instance: ComputeInstance) {
        rdpErrors[instance.key(project: selectedProjectID)] = nil
    }

    /// Чи є у вибраної ВМ активний тунель (для меню).
    var selectedInstanceHasActiveTunnel: Bool {
        guard let instance = selectedInstance else { return false }
        return tunnel(for: instance)?.state.isActive ?? false
    }

    var selectedInstanceHasOpenRDP: Bool {
        guard let instance = selectedInstance else { return false }
        return isRDPOpen(for: instance)
    }

    /// Відкриває (або перевикористовує) тунель і запускає RDP-клієнт.
    func openRDP(for instance: ComputeInstance) async {
        let key = instance.key(project: selectedProjectID)
        if let problem = missingClientMessage(for: connectionSettings(for: key).backend) {
            rdpErrors[key] = problem
            log.error("[\(instance.name)] \(problem)")
            return
        }
        finishOnboarding()
        let tunnelWasActive = tunnels.tunnel(for: key)?.state.isActive ?? false
        guard let tunnel = openTunnel(for: instance) else { return }
        let settings = connectionSettings(for: key)
        rdpSessions[key] = settings.backend
        rdpErrors[key] = nil

        do {
            try await tunnel.waitUntilReady()
        } catch {
            rdpSessions[key] = nil
            rdpErrors[key] = error.localizedDescription
            noteAuthProblem(error.localizedDescription)
            log.error(String(localized: "[\(instance.name)] RDP не запущено: \(error.localizedDescription)"))
            return
        }
        // Поки чекали на тунель, користувач міг натиснути «Закрити RDP».
        guard rdpSessions[key] != nil else { return }

        switch settings.backend {
        case .windowsApp:
            await launchWindowsApp(key: key, port: tunnel.localPort, settings: settings)
        case .freeRDP:
            await launchFreeRDP(key: key, tunnel: tunnel, settings: settings, keepTunnelOnCancel: tunnelWasActive)
        }
    }

    /// Без клієнта немає сенсу відкривати тунель.
    private func missingClientMessage(for backend: ConnectionSettings.Backend) -> String? {
        switch backend {
        case .freeRDP where freeRDPExecutable == nil:
            return String(localized: "FreeRDP не встановлено. Натисніть «Встановити» нижче або оберіть інший RDP-клієнт у «Налаштуваннях підключення».")
        case .windowsApp where !WindowsAppLauncher.isInstalled:
            return String(localized: "Windows App не встановлено — встановіть з App Store.")
        default:
            return nil
        }
    }

    /// «Закрити RDP»: закриває клієнт (FreeRDP або всю Windows App) і тунель.
    private func closeRDP(_ key: InstanceKey) {
        guard let backend = rdpSessions.removeValue(forKey: key) else { return }
        if credentialsRequest?.key == key {
            completeCredentials(nil)
        }
        tunnels.close(key)

        switch backend {
        case .freeRDP:
            freeRDPSessions.terminate(for: key)
        case .windowsApp:
            // Windows App — одна програма на всі підключення: не закриваємо її,
            // поки через неї працюють інші наші ВМ.
            let others = rdpSessions
                .filter { $0.value == .windowsApp && isRDPOpen($0.key) }
                .map(\.key.name)
                .sorted()
            guard others.isEmpty else {
                log.info(String(localized: "[\(key.name)] Тунель закрито; Windows App лишається відкритою — у ній є інші сесії: \(others.joined(separator: ", "))"))
                return
            }
            Task {
                if await WindowsAppLauncher.quit() {
                    log.info(String(localized: "[\(key.name)] Windows App закрито"))
                }
            }
        }
    }

    private func launchWindowsApp(key: InstanceKey, port: UInt16, settings: ConnectionSettings) async {
        do {
            try await WindowsAppLauncher.launch(
                host: "127.0.0.1",
                port: port,
                settings: settings,
                connectionName: key.name
            )
            log.success(String(localized: "[\(key.name)] Windows App запущено → 127.0.0.1:\(String(port))"))
        } catch {
            rdpSessions[key] = nil
            rdpErrors[key] = error.localizedDescription
            log.error(String(localized: "[\(key.name)] Не вдалося запустити Windows App: \(error.localizedDescription)"))
        }
    }

    /// Користувач сам закрив Windows App — її сесій більше немає, тож закриваємо їхні тунелі.
    private func windowsAppDidTerminate() {
        let keys = rdpSessions.filter { $0.value == .windowsApp }.map(\.key)
        for key in keys {
            rdpSessions[key] = nil
            if tunnels.tunnel(for: key)?.state.isActive == true {
                log.info(String(localized: "[\(key.name)] Windows App закрито — закриваю тунель"))
                tunnels.close(key)
            }
        }
    }

    private func observeWindowsApp() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == WindowsAppLauncher.bundleIdentifier else { return }
            MainActor.assumeIsolated {
                AppState.shared.windowsAppDidTerminate()
            }
        }
    }

    var freeRDPExecutable: URL? {
        FreeRDPLocator.locate(customPath: preferences.freeRDPPath)
    }

    var shownFreeRDPPath: String? {
        freeRDPExecutable.map { DemoMode.isActive ? DemoMode.shownFreeRDPPath : $0.path }
    }

    /// Встановлено хоча б один RDP-клієнт (перевіряється заново після повернення в програму).
    var hasRDPClient: Bool {
        _ = environmentRevision
        return WindowsAppLauncher.isInstalled || freeRDPExecutable != nil
    }

    /// Усі кроки «Початку роботи» виконано.
    var isSetupComplete: Bool {
        gcloudStatus.isReady
            && activeAccount != nil
            && !needsReauth
            && !selectedProjectID.isEmpty
            && instancesError == nil
            && hasRDPClient
    }

    /// Запускає FreeRDP. Якщо пароля немає (або сервер його відхилив) — спершу показує
    /// власне вікно входу, щоб FreeRDP не відкривав своє.
    private func launchFreeRDP(
        key: InstanceKey,
        tunnel: IAPTunnel,
        settings initialSettings: ConnectionSettings,
        keepTunnelOnCancel: Bool,
        errorMessage: String? = nil
    ) async {
        guard let executable = freeRDPExecutable else {
            rdpSessions[key] = nil
            log.error(String(localized: "[\(key.name)] FreeRDP не знайдено. Встановіть: \(FreeRDPLocator.installHint)"))
            return
        }
        if FreeRDPLocator.needsXQuartz(executable) {
            log.warning(String(localized: "[\(key.name)] \(executable.lastPathComponent) потребує XQuartz; рекомендовано sdl-freerdp"))
        }

        var settings = initialSettings
        var password: String?
        if errorMessage == nil, settings.automaticLogon, !settings.username.isEmpty {
            let account = keychainAccount(for: key, username: settings.username)
            let keychain = self.keychain
            do {
                // Читання може показати діалог доступу до Keychain — не блокуємо головний потік.
                password = try await Task.detached { try keychain.password(account: account) }.value
            } catch {
                log.warning(String(localized: "[\(key.name)] Не вдалося прочитати пароль з Keychain: \(error.localizedDescription)"))
            }
        }

        // Без NLA FreeRDP не питає пароль — його вводять на екрані входу Windows.
        let needsPrompt = errorMessage != nil
            || (settings.networkLevelAuthentication && (settings.username.isEmpty || password == nil))
        if needsPrompt {
            let request = CredentialsRequest(
                key: key,
                address: "127.0.0.1:\(tunnel.localPort)",
                username: settings.username,
                domain: settings.domain,
                errorMessage: errorMessage,
                rememberByDefault: settings.automaticLogon || errorMessage != nil
            )
            guard let response = await requestCredentials(request) else {
                // Скасовано у вікні входу (або натиснуто «Закрити RDP»).
                guard rdpSessions[key] != nil else { return }
                log.info(String(localized: "[\(key.name)] Вхід скасовано"))
                if keepTunnelOnCancel {
                    rdpSessions[key] = nil
                } else {
                    closeRDP(key)
                }
                return
            }
            guard rdpSessions[key] != nil else { return }

            settings.username = response.username
            settings.domain = response.domain
            password = response.password
            if response.remember {
                settings.automaticLogon = true
                saveConnectionSettings(settings, newPassword: response.password, key: key)
            } else if settings.username != initialSettings.username || settings.domain != initialSettings.domain {
                saveConnectionSettings(settings, newPassword: nil, key: key)
            }
            // Пароль із вікна входу передаємо FreeRDP незалежно від «Автоматичного входу».
            settings.automaticLogon = true

            do {
                try await tunnel.waitUntilReady()
            } catch {
                rdpSessions[key] = nil
                log.error(String(localized: "[\(key.name)] RDP не запущено: \(error.localizedDescription)"))
                return
            }
        }

        do {
            let arguments = try FreeRDPArguments.build(
                host: "127.0.0.1",
                port: tunnel.localPort,
                settings: settings,
                password: password,
                title: "\(key.name) — IAP Connect",
                sdlClient: !FreeRDPLocator.needsXQuartz(executable)
            )
            try freeRDPSessions.launch(executable: executable, arguments: arguments, instance: key)
            if password == nil {
                log.success(String(localized: "[\(key.name)] FreeRDP запущено → 127.0.0.1:\(String(tunnel.localPort))"))
            } else {
                log.success(String(localized: "[\(key.name)] FreeRDP запущено → 127.0.0.1:\(String(tunnel.localPort)) (автовхід)"))
            }
        } catch {
            rdpSessions[key] = nil
            rdpErrors[key] = error.localizedDescription
            log.error(String(localized: "[\(key.name)] Не вдалося запустити FreeRDP: \(error.localizedDescription)"))
        }
    }

    private func freeRDPSessionEnded(_ key: InstanceKey, outcome: FreeRDPOutcome) {
        guard rdpSessions[key] == .freeRDP, freeRDPSessions.count(for: key) == 0 else { return }
        switch outcome {
        case .closedByApp:
            break
        case .normal:
            // Вікно FreeRDP закрили — RDP закрито, тунель більше не потрібен.
            log.info(String(localized: "[\(key.name)] RDP-сесію закрито — закриваю тунель"))
            closeRDP(key)
        case .authenticationFailed:
            guard let tunnel = tunnels.tunnel(for: key), tunnel.state.isActive else {
                rdpSessions[key] = nil
                return
            }
            Task {
                await launchFreeRDP(
                    key: key,
                    tunnel: tunnel,
                    settings: connectionSettings(for: key),
                    keepTunnelOnCancel: false,
                    errorMessage: String(localized: "Сервер відхилив ім'я користувача або пароль. Спробуйте ще раз.")
                )
            }
        case .failed(let problem):
            // Тунель лишаємо (він може перепідключитися), кнопка знову — «Відкрити RDP».
            rdpSessions[key] = nil
            rdpErrors[key] = problem
        }
    }

    // MARK: - Вікно входу

    private func requestCredentials(_ request: CredentialsRequest) async -> CredentialsResponse? {
        completeCredentials(nil)
        return await withCheckedContinuation { continuation in
            credentialsContinuation = continuation
            credentialsRequest = request
        }
    }

    /// Викликається вікном входу: `nil` — скасовано.
    func completeCredentials(_ response: CredentialsResponse?) {
        credentialsRequest = nil
        let continuation = credentialsContinuation
        credentialsContinuation = nil
        continuation?.resume(returning: response)
    }

    func setCustomFreeRDPPath(_ path: String?) {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        preferences.freeRDPPath = (trimmed?.isEmpty ?? true) ? nil : trimmed
        savePreferences()
        if let url = freeRDPExecutable {
            log.info("FreeRDP: \(url.path)")
        } else {
            if let path = preferences.freeRDPPath {
                log.warning(String(localized: "FreeRDP не знайдено за шляхом \(path)"))
            } else {
                log.warning(String(localized: "FreeRDP не знайдено"))
            }
        }
    }

    // MARK: - Налаштування підключення та Keychain

    private func keychainAccount(for instance: ComputeInstance, username: String) -> String {
        keychainAccount(for: instance.key(project: selectedProjectID), username: username)
    }

    private func keychainAccount(for key: InstanceKey, username: String) -> String {
        KeychainStore.account(project: key.project, instance: key.name, username: username)
    }

    func hasStoredPassword(for instance: ComputeInstance, username: String) -> Bool {
        guard !username.isEmpty else { return false }
        return keychain.hasPassword(account: keychainAccount(for: instance, username: username))
    }

    /// Для ВМ збережено все потрібне, щоб FreeRDP увійшов сам.
    func hasSavedLogin(for instance: ComputeInstance) -> Bool {
        _ = settingsRevision
        let settings = connectionSettings(for: instance)
        return settings.backend == .freeRDP && settings.automaticLogon
            && hasStoredPassword(for: instance, username: settings.username)
    }

    /// «Початок роботи»: зберігає вхід Windows і вмикає для ВМ автовхід через FreeRDP.
    @discardableResult
    func saveLogin(username: String, password: String, domain: String, for instance: ComputeInstance) -> Bool {
        var settings = connectionSettings(for: instance)
        settings.backend = .freeRDP
        settings.automaticLogon = true
        settings.username = username.trimmingCharacters(in: .whitespaces)
        settings.domain = domain.trimmingCharacters(in: .whitespaces)
        return saveConnectionSettings(settings, newPassword: password, for: instance)
    }

    /// Пароль для поточного користувача ВМ (може показати запит доступу до Keychain).
    func storedPassword(for instance: ComputeInstance) throws -> String? {
        let username = connectionSettings(for: instance).username
        guard !username.isEmpty else { return nil }
        return try keychain.password(account: keychainAccount(for: instance, username: username))
    }

    /// Зберігає налаштування в JSON, а пароль (якщо введено) — тільки в Keychain.
    @discardableResult
    func saveConnectionSettings(_ settings: ConnectionSettings, newPassword: String?, for instance: ComputeInstance) -> Bool {
        saveConnectionSettings(settings, newPassword: newPassword, key: instance.key(project: selectedProjectID))
    }

    @discardableResult
    func saveConnectionSettings(_ settings: ConnectionSettings, newPassword: String?, key: InstanceKey) -> Bool {
        let errors = settings.validationErrors
        guard errors.isEmpty else {
            log.error(String(localized: "[\(key.name)] Налаштування не збережено: \(errors.joined(separator: "; "))"))
            return false
        }
        do {
            if let password = newPassword, !password.isEmpty {
                guard !settings.username.isEmpty else {
                    log.error(String(localized: "[\(key.name)] Вкажіть ім'я користувача, щоб зберегти пароль"))
                    return false
                }
                try keychain.setPassword(
                    password,
                    account: keychainAccount(for: key, username: settings.username),
                    label: "IAP Connect — \(key.name) (\(settings.qualifiedUsername))"
                )
                log.info(String(localized: "[\(key.name)] Пароль для \(settings.qualifiedUsername) збережено в Keychain"))
            }
            try connectionStore.save(settings, project: key.project, instance: key.name)
            log.success(String(localized: "[\(key.name)] Налаштування підключення збережено"))
            settingsRevision += 1
            return true
        } catch {
            log.error(String(localized: "[\(key.name)] Не вдалося зберегти налаштування: \(error.localizedDescription)"))
            return false
        }
    }

    func deleteStoredPassword(for instance: ComputeInstance, username: String) {
        guard !username.isEmpty else { return }
        do {
            try keychain.deletePassword(account: keychainAccount(for: instance, username: username))
            log.info(String(localized: "[\(instance.name)] Пароль для \(username) видалено з Keychain"))
        } catch {
            log.error("[\(instance.name)] \(error.localizedDescription)")
        }
    }

    /// Повертає типові налаштування і видаляє пароль поточного користувача.
    func resetConnectionSettings(for instance: ComputeInstance) {
        let current = connectionSettings(for: instance)
        deleteStoredPassword(for: instance, username: current.username)
        do {
            try connectionStore.remove(project: selectedProjectID, instance: instance.name)
            log.info(String(localized: "[\(instance.name)] Налаштування підключення скинуто до типових"))
        } catch {
            log.error("[\(instance.name)] \(error.localizedDescription)")
        }
    }

    /// Відкриває connections.json. Пошкоджений файл зберігається як резервна копія, щоб не втратити дані.
    private static func makeConnectionStore(log: EventLog) -> ConnectionSettingsStore {
        if DemoMode.isActive { return ConnectionSettingsStore() }
        guard let file = try? JSONFileStore<ConnectionSettingsStore.FileContents>(fileName: "connections.json") else {
            log.error(String(localized: "Немає доступу до Application Support — налаштування підключень не зберігатимуться"))
            return ConnectionSettingsStore()
        }
        do {
            return try ConnectionSettingsStore(file: file)
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = file.url.deletingLastPathComponent().appendingPathComponent("connections.broken-\(stamp).json")
            try? FileManager.default.moveItem(at: file.url, to: backup)
            log.error(String(localized: "connections.json пошкоджено (\(error.localizedDescription)); збережено як \(backup.lastPathComponent), починаю з типових"))
            return (try? ConnectionSettingsStore(file: file)) ?? ConnectionSettingsStore()
        }
    }

    // MARK: - Завершення

    func shutdown() {
        loginTask?.cancel()
        installer.cancel()
        completeCredentials(nil)
        freeRDPSessions.terminateAll()
        tunnels.terminateAll()
        TemporaryRDPFile.purgeAll()
    }

    // MARK: - Збереження

    private func savePreferences() {
        guard !DemoMode.isActive else { return }
        do {
            try preferencesStore?.save(preferences)
        } catch {
            log.warning(String(localized: "Не вдалося зберегти preferences.json: \(error.localizedDescription)"))
        }
    }
}

/// Запит облікових даних Windows перед запуском FreeRDP.
struct CredentialsRequest: Identifiable {
    let id = UUID()
    let key: InstanceKey
    let address: String
    let username: String
    let domain: String
    /// Пояснення, чому запитуємо знову (наприклад, невірний пароль).
    let errorMessage: String?
    let rememberByDefault: Bool
}

struct CredentialsResponse {
    let username: String
    let domain: String
    let password: String
    let remember: Bool
}
