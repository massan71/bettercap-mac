import SwiftUI
import Charts

struct DashboardView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let s = state.session
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 14)], spacing: 14) {
                    StatCard(title: "Host LAN", value: "\(s?.lan?.hosts?.count ?? 0)", icon: "desktopcomputer")
                    StatCard(title: "Access point WiFi", value: "\(s?.wifi?.aps?.count ?? 0)", icon: "wifi")
                    StatCard(title: "Dispositivi BLE", value: "\(s?.ble?.devices?.count ?? 0)", icon: "dot.radiowaves.left.and.right")
                    StatCard(title: "Moduli attivi", value: "\(s?.modules?.filter(\.isRunning).count ?? 0)", icon: "puzzlepiece.extension")
                }

                HStack(alignment: .top, spacing: 14) {
                    Card(title: "Interfaccia", icon: "network") {
                        EndpointInfo(endpoint: s?.interface)
                    }
                    Card(title: "Gateway", icon: "arrow.triangle.branch") {
                        EndpointInfo(endpoint: s?.gateway)
                    }
                    Card(title: "Sessione", icon: "info.circle") {
                        InfoRow("Versione", s?.version.map { "bettercap \($0)" })
                        InfoRow("Sistema", [s?.os, s?.arch].compactMap { $0 }.joined(separator: " / "))
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            InfoRow("Attiva da", Fmt.uptime(GoDate.parse(s?.startedAt)))
                        }
                        InfoRow("Goroutine", s?.resources?.goroutines.map(String.init))
                        InfoRow("Memoria", Fmt.bytes(s?.resources?.alloc))
                    }
                }

                HStack(alignment: .top, spacing: 14) {
                    Card(title: "Pacchetti", icon: "shippingbox") {
                        let st = s?.packets?.stats
                        InfoRow("Inviati", Fmt.bytes(st?.sent))
                        InfoRow("Ricevuti", Fmt.bytes(st?.received))
                        InfoRow("Pacchetti", Fmt.number(st?.pktsReceived))
                        InfoRow("Errori", Fmt.number(st?.errors))
                    }
                    .frame(maxWidth: 300)

                    Card(title: "Protocolli", icon: "chart.bar") {
                        let protos = (s?.packets?.protos ?? [:]).sorted { $0.value > $1.value }.prefix(10)
                        if protos.isEmpty {
                            Text("Nessun dato: attiva net.recon o net.sniff.")
                                .foregroundStyle(.secondary).font(.callout)
                                .frame(maxWidth: .infinity, minHeight: 120)
                        } else {
                            Chart(Array(protos), id: \.key) { item in
                                BarMark(x: .value("Pacchetti", item.value), y: .value("Protocollo", item.key))
                                    .foregroundStyle(Color.accentColor.gradient)
                                    .annotation(position: .trailing) {
                                        Text(Fmt.number(item.value)).font(.caption2).foregroundStyle(.secondary)
                                    }
                            }
                            .chartXAxis(.hidden)
                            .frame(height: CGFloat(max(120, protos.count * 22)))
                        }
                    }
                }

                Card(title: "Moduli rapidi", icon: "switch.2") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), alignment: .leading)], alignment: .leading, spacing: 10) {
                        ForEach(["net.recon", "net.probe", "net.sniff", "wifi.recon", "ble.recon", "events.stream", "arp.spoof", "dns.spoof"], id: \.self) { m in
                            if s?.module(m) != nil { ModuleToggle(module: m) }
                        }
                    }
                }

                TopTalkers()

                if state.launchedPID != nil {
                    Card(title: "Output del processo", icon: "doc.plaintext") {
                        ScrollViewReader { proxy in
                            ScrollView {
                                Text(state.processLog.isEmpty ? "—" : state.processLog)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Color.clear.frame(height: 1).id("end")
                            }
                            .frame(height: 180)
                            .onChange(of: state.processLog) { proxy.scrollTo("end") }
                        }
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("Dashboard")
    }
}

struct TopTalkers: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let traffic = state.session?.packets?.traffic ?? [:]
        let hosts = state.session?.lan?.hosts ?? []
        let rows = traffic.map { (ip: $0.key, sent: $0.value.sent ?? 0, recv: $0.value.received ?? 0) }
            .sorted { $0.sent + $0.recv > $1.sent + $1.recv }
            .prefix(8)
        if !rows.isEmpty {
            Card(title: "Traffico per host", icon: "arrow.up.arrow.down") {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                    GridRow {
                        Text("IP").bold(); Text("Nome").bold(); Text("Inviati").bold(); Text("Ricevuti").bold()
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(rows), id: \.ip) { r in
                        GridRow {
                            Text(r.ip).font(.callout.monospaced())
                            Text(hosts.first { $0.ipv4 == r.ip }?.displayName ?? "").foregroundStyle(.secondary)
                            Text(Fmt.bytes(r.sent)).monospacedDigit()
                            Text(Fmt.bytes(r.recv)).monospacedDigit()
                        }
                    }
                }
            }
        }
    }
}

struct StatCard: View {
    let title: String
    let value: String
    let icon: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 40, height: 40)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.title.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                Text(title).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct Card<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct InfoRow: View {
    let label: String
    let value: String?
    init(_ label: String, _ value: String?) { self.label = label; self.value = value }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value?.isEmpty == false ? value! : "—")
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }
}

struct EndpointInfo: View {
    let endpoint: Endpoint?
    var body: some View {
        InfoRow("Nome", endpoint?.hostname)
        InfoRow("IPv4", endpoint?.ipv4)
        InfoRow("IPv6", endpoint?.ipv6)
        InfoRow("MAC", endpoint?.mac)
        InfoRow("Vendor", endpoint?.vendor)
    }
}
