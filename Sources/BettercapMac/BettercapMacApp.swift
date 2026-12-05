import SwiftUI
import AppKit

@main
struct BettercapMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var state = AppState.shared

    var body: some Scene {
        WindowGroup("Bettercap") {
            ContentView()
                .environment(state)
                .frame(minWidth: 1050, minHeight: 680)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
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
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when run as a bare executable (swift run) rather than a .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // Optional: --connect http://user:pass@host:port to attach immediately.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--connect"), i + 1 < args.count,
           let url = URL(string: args[i + 1]), let host = url.host {
            MainActor.assumeIsolated {
                let state = AppState.shared
                state.connectConfig = ConnectionConfig(host: host, port: url.port ?? 8081,
                                                       username: url.user ?? "user", password: url.password ?? "")
                Task { await state.connect() }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppState.shared.shutdownSync()
        }
    }
}
