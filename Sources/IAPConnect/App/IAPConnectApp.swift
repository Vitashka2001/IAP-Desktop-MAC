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
            CommandGroup(replacing: .sidebar) {
                Button(state.isSidebarVisible ? "Сховати бічну панель" : "Показати бічну панель") {
                    state.toggleSidebar()
                }
                .keyboardShortcut("s", modifiers: [.control, .command])
            }
            CommandMenu("ВМ") {
                Button("Знайти ВМ") { state.focusSearch() }
                    .keyboardShortcut("f", modifiers: .command)

                Button("Оновити список") {
                    Task { await state.refreshInstances() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!state.gcloudStatus.isReady)

                Divider()

                Button("Відкрити RDP") {
                    if let instance = state.selectedInstance {
                        Task { await state.openRDP(for: instance) }
                    }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(state.selectedInstance == nil || !state.gcloudStatus.isReady || state.selectedInstanceHasOpenRDP)

                Button("Відкрити тільки тунель") {
                    if let instance = state.selectedInstance {
                        state.openTunnel(for: instance)
                    }
                }
                .keyboardShortcut(.return, modifiers: [.command, .option])
                .disabled(state.selectedInstance == nil || !state.gcloudStatus.isReady)

                Button(state.selectedInstanceHasOpenRDP ? "Закрити RDP" : "Закрити тунель") {
                    if let instance = state.selectedInstance {
                        state.closeConnection(for: instance)
                    }
                }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(!state.selectedInstanceHasActiveTunnel)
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
        ClickFocusMonitor.install()
        #if DEBUG
        installDebugHooks()
        #endif
    }

    #if DEBUG
    /// Тільки debug-збірка: керування вікном ззовні для перевірки анімацій.
    ///   `IAPCONNECT_DEBUG_HOOKS=1 .build/debug/IAPConnect`, потім
    ///   distributed notification `io.github.vitashka2001.iapconnect.debug.toggleSidebar`.
    private func installDebugHooks() {
        guard ProcessInfo.processInfo.environment["IAPCONNECT_DEBUG_HOOKS"] == "1" else { return }
        if ProcessInfo.processInfo.environment["IAPCONNECT_DEBUG_APPEARANCE"] == "dark" {
            MainActor.assumeIsolated { NSApp.appearance = NSAppearance(named: .darkAqua) }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.vitashka2001.iapconnect.debug.toggleSidebar"),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first { $0.isVisible }?.makeKeyAndOrderFront(nil)
                AppState.shared.toggleSidebar()
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.vitashka2001.iapconnect.debug.dumpViews"),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                @MainActor func walk(_ view: NSView, _ depth: Int) {
                    let name = String(describing: type(of: view)) + (view is NSTableView ? " [NSTableView]" : "")
                    if name.contains("Table") || name.contains("Outline") || name.contains("TextField") || name.contains("Collection") {
                        FileHandle.standardError.write(Data("\(String(repeating: " ", count: depth))\(name) \(view.frame)\n".utf8))
                    }
                    view.subviews.forEach { walk($0, depth + 1) }
                }
                for window in NSApp.windows where window.isVisible {
                    if let root = window.contentView?.superview { walk(root, 0) }
                    FileHandle.standardError.write(Data("firstResponder: \(String(describing: window.firstResponder))\n".utf8))
                }
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.vitashka2001.iapconnect.debug.focusSearch"),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first { $0.isVisible }?.makeKeyAndOrderFront(nil)
                AppState.shared.focusSearch()
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.vitashka2001.iapconnect.debug.toggleSidebarSwiftUI"),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first { $0.isVisible }?.makeKeyAndOrderFront(nil)
                AppState.shared.toggleSidebar()
            }
        }
    }
    #endif

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let active = AppState.shared.tunnels.activeTunnels
        if !active.isEmpty && !isSystemShutdown {
            let alert = NSAlert()
            alert.messageText = active.count == 1
                ? "Закрити активний тунель і вийти?"
                : "Закрити \(active.count) активні тунелі й вийти?"
            alert.informativeText = "RDP-сесії через ці тунелі буде розірвано:\n"
                + active.map { "• \($0.key.name) (127.0.0.1:\($0.localPort))" }.joined(separator: "\n")
            alert.addButton(withTitle: "Вийти")
            alert.addButton(withTitle: "Скасувати")
            alert.alertStyle = .warning
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        AppState.shared.shutdown()
        return .terminateNow
    }

    /// Вихід із системи / перезавантаження / вимкнення — без діалогу, щоб не блокувати macOS.
    private var isSystemShutdown: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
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
