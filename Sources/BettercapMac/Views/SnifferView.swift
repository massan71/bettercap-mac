import SwiftUI

struct SnifferView: View {
    @Environment(AppState.self) private var state
    @State private var search = ""
    @State private var proto = "tutti"
    @State private var selection: SniffRecord.ID?
    @State private var follow = true
    @State private var showSettings = false

    var body: some View {
        let rows = filtered
        VSplitView {
            VStack(spacing: 0) {
                protoBar
                Divider()
                ScrollViewReader { proxy in
                    Table(rows, selection: $selection) {
                        TableColumn("Ora") { r in
                            Text(Fmt.clock(r.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .width(64)
                        TableColumn("Protocollo") { r in
                            Text(r.protocolName).font(.caption.monospaced().bold())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(color(r.protocolName).opacity(0.16), in: Capsule())
                                .foregroundStyle(color(r.protocolName))
                        }
                        .width(min: 70, ideal: 90)
                        TableColumn("Da") { r in Text(r.from).font(.callout.monospaced()).lineLimit(1) }
                            .width(min: 100, ideal: 150)
                        TableColumn("A") { r in Text(r.to).font(.callout.monospaced()).lineLimit(1) }
                            .width(min: 100, ideal: 150)
                        TableColumn("Messaggio") { r in Text(r.message).lineLimit(1).font(.callout) }
                    }
                    .onChange(of: rows.count) {
                        if follow, let last = rows.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            .frame(minHeight: 260)

            if let r = state.sniffs.first(where: { $0.id == selection }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(r.protocolName)  \(r.from) → \(r.to)").font(.headline.monospaced())
                        Text(r.message).textSelection(.enabled)
                        if let p = r.payload, !p.isEmpty {
                            Divider()
                            Text(p.pretty).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                .frame(minHeight: 120, idealHeight: 220)
            }
        }
        .overlay {
            if state.sniffs.isEmpty {
                EmptyHint(icon: "eye", title: "Nessun pacchetto catturato",
                          message: "Attiva net.sniff. Imposta net.sniff.local su true per vedere anche il traffico di questo Mac.")
            }
        }
        .searchable(text: $search, prompt: "Filtra per host o contenuto")
        .toolbar {
            ToolbarItemGroup {
                ModuleToggle(module: "net.sniff")
                Button { showSettings.toggle() } label: { Label("Impostazioni", systemImage: "slider.horizontal.3") }
                    .popover(isPresented: $showSettings, arrowEdge: .bottom) { SnifferSettings() }
                Toggle(isOn: $follow) { Label("Segui", systemImage: "arrow.down.to.line") }
                Button { Exporter.sniffs(rows) } label: { Label("Esporta CSV", systemImage: "square.and.arrow.up") }
                    .disabled(rows.isEmpty)
                Button { state.clearSniffs(); selection = nil } label: { Label("Svuota", systemImage: "trash") }
            }
        }
        .navigationTitle("Sniffer")
        .navigationSubtitle("\(rows.count) di \(state.sniffs.count)")
    }

    private var protoBar: some View {
        let counts = Dictionary(grouping: state.sniffs, by: \.protocolName).mapValues(\.count)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("tutti", "Tutti", state.sniffs.count)
                ForEach(counts.keys.sorted(), id: \.self) { p in chip(p, p, counts[p] ?? 0) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
    }

    private func chip(_ value: String, _ label: String, _ n: Int) -> some View {
        Button { proto = value } label: {
            HStack(spacing: 4) {
                Text(label).font(.caption.bold())
                Text("\(n)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(proto == value ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func color(_ p: String) -> Color {
        switch p {
        case "HTTP", "HTTP.REQUEST", "HTTP.RESPONSE": return .blue
        case "HTTPS", "TLS": return .green
        case "DNS", "MDNS": return .orange
        case "FTP", "TELNET", "NTLM", "KRB5": return .red
        default: return .purple
        }
    }

    private var filtered: [SniffRecord] {
        let q = search.lowercased()
        return state.sniffs.filter { r in
            (proto == "tutti" || r.protocolName == proto)
                && (q.isEmpty || r.from.lowercased().contains(q) || r.to.lowercased().contains(q) || r.message.lowercased().contains(q))
        }
    }
}

struct SnifferSettings: View {
    @Environment(AppState.self) private var state
    @State private var local = false
    @State private var verbose = false
    @State private var filter = ""
    @State private var regexp = ""
    @State private var output = ""
    @State private var busy = false

    var body: some View {
        Form {
            Toggle("Includi traffico locale (net.sniff.local)", isOn: $local)
            Toggle("Verboso (net.sniff.verbose)", isOn: $verbose)
            TextField("Filtro BPF", text: $filter, prompt: Text("es. not arp and port 80"))
            TextField("Regexp contenuto", text: $regexp, prompt: Text("opzionale"))
            HStack {
                TextField("Salva su pcap", text: $output, prompt: Text("percorso file .pcap, opzionale"))
                Button("Scegli…") { if let p = Exporter.choosePcapPath() { output = p } }
            }
            Text("Con un file pcap impostato, net.sniff registra tutti i pacchetti catturati (apribile con Wireshark).")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(state.session?.isRunning("net.sniff") == true ? "Applica e riavvia" : "Applica") {
                    busy = true
                    Task {
                        await state.apply(params: [
                            "net.sniff.local": local ? "true" : "false",
                            "net.sniff.verbose": verbose ? "true" : "false",
                            "net.sniff.filter": filter,
                            "net.sniff.regexp": regexp,
                            "net.sniff.output": output,
                        ], restart: "net.sniff")
                        busy = false
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .onAppear {
            local = state.param("net.sniff.local") == "true"
            verbose = state.param("net.sniff.verbose") == "true"
            filter = state.param("net.sniff.filter")
            regexp = state.param("net.sniff.regexp")
            output = state.param("net.sniff.output")
        }
    }
}
