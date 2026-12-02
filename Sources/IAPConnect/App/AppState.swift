import AppKit
import Foundation
import Observation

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

    var selectedInstance: ComputeInstance? {
        instances.first { $0.id == selectedInstanceID }
    }

    let log = EventLog()
    let tunnels: TunnelManager

    private(set) var preferences = AppPreferences()

    @ObservationIgnored private let preferencesStore: JSONFileStore<AppPreferences>?
    @ObservationIgnored private var loginTask: Task<Void, Never>?
    @ObservationIgnored private var didBootstrap = false
    @ObservationIgnored private var instancesLoadToken = 0

    init() {
        tunnels = TunnelManager(log: log)
        preferencesStore = try? JSONFileStore<AppPreferences>(fileName: "preferences.json")
        do {
            preferences = try preferencesStore?.load() ?? AppPreferences()
        } catch {
            log.warning("Не вдалося прочитати preferences.json: \(error.localizedDescription)")
        }
    }

    // MARK: - Запуск

    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true
        log.info("IAP Connect запущено")
        await reloadGCloud()
    }

    /// Пошук gcloud → перевірка → акаунти → проєкти → ВМ.
    func reloadGCloud() async {
        gcloudStatus = .searching
        client = nil

        switch GCloudLocator.locate(customPath: preferences.gcloudPath) {
        case .notFound:
            gcloudStatus = .notFound
            log.error("gcloud не знайдено. Вкажіть шлях у Налаштуваннях (⌘,).")
            return
        case .invalidCustomPath(let path):
            gcloudStatus = .invalidCustomPath(path)
            log.error("За вказаним шляхом немає gcloud: \(path)")
            return
        case .found(let url):
            let candidate = GCloudClient(executable: url)
            do {
                let version = try await candidate.version()
                client = candidate
                gcloudStatus = .ready(path: url.path, version: version)
                log.info("gcloud \(version): \(url.path)")
            } catch {
                gcloudStatus = .broken(path: url.path, message: error.localizedDescription)
                log.error("gcloud не працює (\(url.path)): \(error.localizedDescription)")
                return
            }
        }

        await refreshAccounts()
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
                log.info("Активний акаунт: \(active)")
            } else {
                log.warning("Немає активного акаунта gcloud — натисніть «Увійти»")
            }
        } catch {
            accounts = []
            log.error("gcloud auth list: \(error.localizedDescription)")
        }
    }

    func login() {
        guard let client, !isLoggingIn else { return }
        isLoggingIn = true
        log.info("Запускаю gcloud auth login — завершіть вхід у браузері")
        loginTask = Task {
            defer {
                isLoggingIn = false
                loginTask = nil
            }
            do {
                try await client.login()
                log.success("Вхід виконано")
                await refreshAccounts()
                await loadProjects()
                await refreshInstances()
            } catch is CancellationError {
                log.warning("Вхід скасовано")
            } catch {
                log.error("gcloud auth login: \(error.localizedDescription)")
            }
        }
    }

    func cancelLogin() {
        loginTask?.cancel()
    }

    func switchAccount(to account: String) async {
        guard let client else { return }
        do {
            try await client.setActiveAccount(account)
            log.info("Перемкнуто на акаунт \(account)")
            await refreshAccounts()
            await loadProjects()
            await refreshInstances()
        } catch {
            log.error("Не вдалося перемкнути акаунт: \(error.localizedDescription)")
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
            log.warning("Не вдалося отримати список проєктів (можна ввести ID вручну): \(error.localizedDescription)")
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
        guard let client, !selectedProjectID.isEmpty else { return }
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
            if selectedInstanceID == nil {
                selectedInstanceID = list.first(where: \.isWindows)?.id ?? list.first?.id
            }
            log.info("Проєкт \(project): ВМ — \(list.count)")
        } catch {
            guard token == instancesLoadToken, project == selectedProjectID else { return }
            instancesError = error.localizedDescription
            log.error("gcloud compute instances list: \(error.localizedDescription)")
        }
    }

    // MARK: - Тунелі та RDP

    func tunnel(for instance: ComputeInstance) -> IAPTunnel? {
        tunnels.tunnel(for: instance.key(project: selectedProjectID))
    }

    /// Налаштування підключення для ВМ. На етапі 1 — типові значення.
    func connectionSettings(for instance: ComputeInstance) -> ConnectionSettings {
        ConnectionSettings()
    }

    @discardableResult
    func openTunnel(for instance: ComputeInstance) -> IAPTunnel? {
        guard let client else {
            log.error("gcloud не готовий")
            return nil
        }
        if instance.status != .running {
            log.warning("[\(instance.name)] ВМ має статус \(instance.rawStatus) — тунель, найімовірніше, не відкриється")
        }
        do {
            return try tunnels.open(
                key: instance.key(project: selectedProjectID),
                gcloud: client,
                settings: connectionSettings(for: instance)
            )
        } catch {
            log.error("[\(instance.name)] \(error.localizedDescription)")
            return nil
        }
    }

    func closeTunnel(for instance: ComputeInstance) {
        tunnels.close(instance.key(project: selectedProjectID))
    }

    /// Відкриває (або перевикористовує) тунель і запускає RDP-клієнт.
    func openRDP(for instance: ComputeInstance) async {
        guard let tunnel = openTunnel(for: instance) else { return }
        do {
            try await tunnel.waitUntilReady()
        } catch {
            log.error("[\(instance.name)] RDP не запущено: \(error.localizedDescription)")
            return
        }

        let settings = connectionSettings(for: instance)
        do {
            try await WindowsAppLauncher.launch(
                host: "127.0.0.1",
                port: tunnel.localPort,
                settings: settings,
                connectionName: instance.name
            )
            log.success("[\(instance.name)] Windows App запущено → 127.0.0.1:\(tunnel.localPort)")
        } catch {
            log.error("[\(instance.name)] Не вдалося запустити Windows App: \(error.localizedDescription)")
        }
    }

    // MARK: - Завершення

    func shutdown() {
        loginTask?.cancel()
        tunnels.terminateAll()
        TemporaryRDPFile.purgeAll()
    }

    // MARK: - Збереження

    private func savePreferences() {
        do {
            try preferencesStore?.save(preferences)
        } catch {
            log.warning("Не вдалося зберегти preferences.json: \(error.localizedDescription)")
        }
    }
}
