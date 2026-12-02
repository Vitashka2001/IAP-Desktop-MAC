import AppKit
import SwiftUI

@main
struct IAPConnectApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let state = AppState.shared

    var body: some Scene {
        Window("IAP Connect", id: "main") {
            ContentView()
                .environment(state)
                .frame(minWidth: 900, minHeight: 580)
                .task { await state.bootstrap() }
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("ВМ") {
                Button("Оновити список") {
                    Task { await state.refreshInstances() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!state.gcloudStatus.isReady)
            }
        }

        Settings {
            AppSettingsView()
                .environment(state)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        installSignalHandlers()
        // При запуску через `swift run` (без .app-бандла) програма інакше не отримає вікно і Dock-іконку.
        if Bundle.main.bundleIdentifier == nil {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
        TemporaryRDPFile.purgeAll()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppState.shared.shutdown()
        return .terminateNow
    }

    /// SIGTERM/SIGINT/SIGHUP (kill, вихід із системи, Ctrl+C у терміналі) AppKit сам не обробляє —
    /// без цього процеси gcloud лишилися б сиротами.
    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated {
                    AppState.shared.shutdown()
                    exit(0)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    /// Закриття вікна не завершує програму: тунелі мають жити, поки працює RDP-сесія.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
