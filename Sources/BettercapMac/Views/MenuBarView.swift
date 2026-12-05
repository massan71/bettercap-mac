import SwiftUI

/// Contents of the menu bar extra.
struct MenuBarView: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let s = state.session
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(state.phase == .connected ? Color.green : Color.secondary).frame(width: 9, height: 9)
                Text(statusText).font(.headline)
                Spacer()
                if state.phase == .launching || state.phase == .connecting { ProgressView().controlSize(.small) }
            }

            if state.phase == .connected {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    row("Host LAN", "\(s?.lan?.hosts?.count ?? 0)")
                    row("Reti WiFi", "\(s?.wifi?.aps?.count ?? 0)")
                    row("Dispositivi BLE", "\(BLEScanner.shared.devices.count)")
                    row("Moduli attivi", s?.modules?.filter(\.isRunning).map(\.name).joined(separator: ", ") ?? "—")
                    if let p = state.activeProfileName { row("Profilo", p) }
                }
                .font(.callout)

                let recent = (s?.lan?.hosts ?? []).sorted { $0.firstSeenDate > $1.firstSeenDate }.prefix(5)
                if !recent.isEmpty {
                    Divider()
                    Text("Ultimi host").font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(recent)) { h in
                        HStack {
                            Text(h.ip).font(.caption.monospaced())
                            Text(h.displayName == h.ip ? h.vendorName : h.displayName)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Text(Fmt.ago(h.firstSeenDate)).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
            } else if let err = state.lastError {
                Text(err).font(.caption).foregroundStyle(.red).lineLimit(4)
            }

            Divider()
            HStack {
                if state.phase == .connected {
                    Button("Ferma bettercap", role: .destructive) { Task { await state.stopBettercap() } }
                } else {
                    Button("Avvia bettercap") { Task { await state.launch() } }
                        .disabled(state.phase == .launching || state.phase == .connecting)
                }
                Spacer()
                Button("Apri finestra") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
            @Bindable var notifier = Notifier.shared
            Toggle("Notifica i nuovi host", isOn: $notifier.newHosts).toggleStyle(.checkbox).font(.caption)
            HStack {
                SettingsLink { Text("Impostazioni…") }.font(.caption)
                Spacer()
                Button("Esci") { NSApp.terminate(nil) }.font(.caption)
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private var statusText: String {
        switch state.phase {
        case .connected: return state.usingHelper || state.launchedPID != nil ? "bettercap attivo" : "Collegato"
        case .launching: return "Avvio in corso…"
        case .connecting: return "Connessione…"
        case .disconnected: return "bettercap fermo"
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v).lineLimit(2)
        }
    }
}
