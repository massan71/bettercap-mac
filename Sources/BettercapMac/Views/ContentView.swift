import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case hosts = "Host LAN"
    case wifi = "WiFi"
    case ble = "Bluetooth LE"
    case modules = "Moduli"
    case events = "Eventi"
    case sniffer = "Sniffer"
    case caplets = "Caplet"
    case console = "Console"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .dashboard: return "gauge.with.dots.needle.33percent"
        case .hosts: return "desktopcomputer"
        case .wifi: return "wifi"
        case .ble: return "dot.radiowaves.left.and.right"
        case .modules: return "puzzlepiece.extension"
        case .events: return "list.bullet.rectangle"
        case .sniffer: return "eye"
        case .caplets: return "doc.text.magnifyingglass"
        case .console: return "terminal"
        }
    }
}

struct ContentView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Group {
            if state.phase == .connected {
                MainView()
            } else {
                ConnectView()
            }
        }
        .alert("Errore", isPresented: Binding(
            get: { state.lastError != nil && state.phase == .connected },
            set: { if !$0 { state.lastError = nil } })
        ) {
            Button("OK") { state.lastError = nil }
        } message: {
            Text(state.lastError ?? "")
        }
    }
}

struct MainView: View {
    @Environment(AppState.self) private var state
    @State private var selection: SidebarItem? = .dashboard
    @State private var confirmStop = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(SidebarItem.allCases) { s in
                    Label(s.rawValue, systemImage: s.icon)
                        .badge(badge(for: s))
                        .tag(s)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) { StatusFooter() }
        } detail: {
            switch selection ?? .dashboard {
            case .dashboard: DashboardView()
            case .hosts: HostsView()
            case .wifi: WiFiView()
            case .ble: BLEView()
            case .modules: ModulesView()
            case .events: EventsView()
            case .sniffer: SnifferView()
            case .caplets: CapletsView()
            case .console: ConsoleView()
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await state.refresh() } } label: {
                    Label("Aggiorna", systemImage: "arrow.clockwise")
                }
                Button { state.disconnect() } label: {
                    Label("Disconnetti", systemImage: "bolt.horizontal.circle")
                }
                .help("Scollega l'app lasciando bettercap in esecuzione")
                Button(role: .destructive) { confirmStop = true } label: {
                    Label("Ferma bettercap", systemImage: "stop.circle")
                }
                .help("Chiude la sessione bettercap")
            }
        }
        .confirmationDialog("Fermare bettercap?", isPresented: $confirmStop) {
            Button("Ferma", role: .destructive) { Task { await state.stopBettercap() } }
        } message: {
            Text("Tutti i moduli attivi verranno fermati e la sessione chiusa.")
        }
    }

    private func badge(for s: SidebarItem) -> Int {
        switch s {
        case .hosts: return state.session?.lan?.hosts?.count ?? 0
        case .wifi: return state.session?.wifi?.aps?.count ?? 0
        case .ble: return BLEScanner.shared.devices.count
        case .modules: return state.session?.modules?.filter(\.isRunning).count ?? 0
        default: return 0
        }
    }
}

struct StatusFooter: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(state.session?.active == false ? .orange : .green).frame(width: 8, height: 8)
                Text(verbatim: state.client.map { "\($0.config.host):\(String($0.config.port))" } ?? "")
                    .font(.caption.monospaced())
            }
            Text(state.launchedPID.map { "Avviato dall'app · pid \($0)" } ?? "Istanza esterna")
                .font(.caption2).foregroundStyle(.secondary)
            if !state.streamStatus.isEmpty {
                Text("Eventi: \(state.streamStatus)").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
    }
}

// MARK: - Shared small views

struct ModuleToggle: View {
    @Environment(AppState.self) private var state
    let module: String
    var label: String? = nil
    @State private var busy = false

    var body: some View {
        let running = state.session?.isRunning(module) ?? false
        HStack(spacing: 6) {
            if busy { ProgressView().controlSize(.small) }
            Toggle(isOn: Binding(
                get: { running },
                set: { on in
                    busy = true
                    Task { await state.setModule(module, running: on); busy = false }
                })
            ) {
                Text(label ?? module).font(.callout.monospaced())
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(busy || state.session?.module(module) == nil)
        }
        .help(state.session?.module(module)?.description ?? "Modulo non disponibile")
    }
}

struct EmptyHint: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(message)
        }
    }
}

struct RSSIBars: View {
    let rssi: Int
    var body: some View {
        let level = rssi >= -55 ? 4 : rssi >= -67 ? 3 : rssi >= -78 ? 2 : rssi >= -88 ? 1 : 0
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i < level ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(width: 3, height: CGFloat(4 + i * 3))
            }
            Text("\(rssi)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).padding(.leading, 3)
        }
    }
}

func copyToPasteboard(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}
