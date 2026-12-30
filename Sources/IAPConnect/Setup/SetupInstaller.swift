import Foundation
import Observation

/// Черга встановлення для «Початку роботи»: за потреби спершу Homebrew, далі `brew install …`.
@MainActor
@Observable
final class SetupInstaller {
    enum Phase: Equatable {
        case idle
        /// Завантаження Homebrew.pkg, 0…1.
        case downloadingHomebrew(Double)
        /// Користувач має пройти інсталятор Homebrew.
        case waitingForHomebrew(HomebrewSetup.Method)
        case installing(SetupComponent)
        case failed(SetupComponent, String)
    }

    /// Кроки, які в тестах підміняються.
    struct Actions {
        var locateBrew: @MainActor () -> URL? = { Homebrew.locate() }
        var canInstallHomebrew: @MainActor () -> Bool = { HostInfo.isAdministrator }
        var isInstalled: @MainActor (SetupComponent) -> Bool
        var didInstall: @MainActor (SetupComponent) -> Void
    }

    private(set) var phase: Phase = .idle
    /// Що ще не встановлено; перший елемент — поточний (або той, на якому сталася помилка).
    private(set) var queue: [SetupComponent] = []
    /// Останні рядки виводу brew.
    private(set) var output: [String] = []

    @ObservationIgnored var actions: Actions
    @ObservationIgnored private let log: EventLog
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var homebrewInstaller: URL?

    static let outputLimit = 400

    init(log: EventLog, actions: Actions) {
        self.log = log
        self.actions = actions
    }

    /// Окреме поле, а не `task != nil`: за ним стежать представлення.
    private(set) var isBusy = false

    func isQueued(_ component: SetupComponent) -> Bool {
        isBusy && queue.contains(component)
    }

    /// Ставить у чергу те, чого ще немає. Повторний виклик під час роботи лише доповнює чергу.
    func install(_ components: [SetupComponent]) {
        let missing = components.filter { !queue.contains($0) && !actions.isInstalled($0) }
        if isBusy {
            queue += missing
            return
        }
        queue = components.filter { !actions.isInstalled($0) }
        guard !queue.isEmpty else {
            phase = .idle
            return
        }
        output = []
        isBusy = true
        task = Task { [weak self] in await self?.run() }
    }

    /// Продовжити з того місця, де сталася помилка.
    func retry() {
        guard !isBusy else { return }
        install(queue)
    }

    func cancel() {
        task?.cancel()
    }

    func dismissError() {
        guard !isBusy else { return }
        phase = .idle
        queue = []
    }

    /// Ще раз показати вікно інсталятора Homebrew.
    func reopenHomebrewInstaller() {
        guard let homebrewInstaller else { return }
        try? HomebrewSetup.open(homebrewInstaller)
    }

    // MARK: - Виконання

    private func run() async {
        defer {
            task = nil
            isBusy = false
        }
        do {
            let brew = try await ensureHomebrew()
            while let component = queue.first {
                try Task.checkCancellation()
                try await install(component, brew: brew)
                queue.removeFirst()
                actions.didInstall(component)
            }
            phase = .idle
        } catch is CancellationError {
            log.warning(String(localized: "Встановлення скасовано"))
            phase = .idle
            queue = []
        } catch {
            let component = queue.first ?? .gcloud
            log.error(String(localized: "Не вдалося встановити \(component.title): \(error.localizedDescription)"))
            phase = .failed(component, error.localizedDescription)
        }
    }

    private func ensureHomebrew() async throws -> URL {
        if let brew = actions.locateBrew() { return brew }
        guard actions.canInstallHomebrew() else { throw HomebrewSetup.SetupError.notAdministrator }

        let method = HomebrewSetup.method
        log.info(String(localized: "Homebrew не знайдено — готую його офіційний інсталятор"))
        if method == .package { phase = .downloadingHomebrew(0) }
        let file = try await HomebrewSetup.prepare(method) { [weak self] fraction in
            Task { @MainActor in self?.noteDownload(fraction) }
        }
        homebrewInstaller = file
        defer {
            homebrewInstaller = nil
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
        try Task.checkCancellation()
        phase = .waitingForHomebrew(method)
        try HomebrewSetup.open(file)
        let brew = try await HomebrewSetup.waitUntilInstalled(method)
        log.success(String(localized: "Homebrew встановлено"))
        return brew
    }

    private func noteDownload(_ fraction: Double) {
        // Оновлюємо відсотками, а не на кожен пакет, і лише поки завантаження ще триває.
        guard case .downloadingHomebrew(let current) = phase, fraction - current >= 0.01 || fraction >= 1 else { return }
        phase = .downloadingHomebrew(fraction)
    }

    private func install(_ component: SetupComponent, brew: URL) async throws {
        phase = .installing(component)
        output = []
        log.info(String(localized: "Встановлюю \(component.title): \(component.command)"))

        let (lines, feed) = AsyncStream.makeStream(of: String.self)
        let reader = Task { [weak self] in
            for await line in lines { self?.append(line) }
        }
        let exitCode: Int32
        do {
            exitCode = try await StreamingProcess.run(
                executable: brew,
                arguments: component.brewArguments,
                environment: Homebrew.environment()
            ) { feed.yield($0) }
        } catch {
            feed.finish()
            throw error
        }
        feed.finish()
        await reader.value

        if actions.isInstalled(component) {
            // Код може бути ненульовим і тоді, коли сама програма вже стоїть (напр. збій зайвого кроку).
            if exitCode != 0 {
                log.warning(Homebrew.failureMessage(output: output, exitCode: exitCode))
            }
            log.success(String(localized: "\(component.title) встановлено"))
        } else if exitCode != 0 {
            throw ProcessError.failed(code: exitCode, message: Homebrew.failureMessage(output: output, exitCode: exitCode))
        } else {
            throw ProcessError.failed(
                code: 0,
                message: String(localized: "brew завершився без помилок, але \(component.title) не знайдено. Перевірте шлях у Налаштуваннях.")
            )
        }
    }

    private func append(_ line: String) {
        output.append(line)
        if output.count > Self.outputLimit { output.removeFirst(output.count - Self.outputLimit) }
    }
}
