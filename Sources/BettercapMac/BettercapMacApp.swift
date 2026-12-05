import SwiftUI
import AppKit

@main
struct BettercapMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var state = AppState.shared
    @State private var updater = AppUpdater.shared

    var body: some Scene {
        Window("Bettercap", id: "main") {
            ContentView()
                .environment(state)
                .frame(minWidth: 1050, minHeight: 680)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("Controlla aggiornamenti…") { updater.checkForUpdates() }
                    .disabled(!updater.available)
            }
            CommandMenu("Sessione") {
                Button("Aggiorna") { Task { await state.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(state.phase != .connected)
                Button("Disconnetti") { state.disconnect() }
                    .disabled(state.phase != .connected)
                Divider()
                Button("Ferma bettercap") { Task { await state.stopBettercap() } }
                    .disabled(state.phase != .connected)
            }
        }

        MenuBarExtra {
            MenuBarView().environment(state)
        } label: {
            Image(systemName: state.phase == .connected
                  ? "antenna.radiowaves.left.and.right"
                  : "antenna.radiowaves.left.and.right.slash")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environment(state)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when run as a bare executable (swift run) rather than a .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        MainActor.assumeIsolated {
            let state = AppState.shared
            if Notifier.shared.newHosts || Notifier.shared.newNetworks { Notifier.shared.requestAuthorization() }

            // Optional: --connect http://user:pass@host:port to attach immediately.
            let args = CommandLine.arguments
            if let i = args.firstIndex(of: "--connect"), i + 1 < args.count,
               let url = URL(string: args[i + 1]), let host = url.host {
                state.connectConfig = ConnectionConfig(host: host, port: url.port ?? 8081,
                                                       username: url.user ?? "user", password: url.password ?? "")
                Task { await state.connect() }
            } else {
                // Reattach to a bettercap the helper kept running.
                Task { await state.restoreHelperSession() }
            }
        }
    }

    /// Closing the window keeps the app in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppState.shared.shutdownSync()
        }
    }
}
