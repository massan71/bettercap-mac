import SwiftUI

struct HostsView: View {
    @Environment(AppState.self) private var state
    @State private var search = ""
    @State private var selection: Endpoint.ID?
    @State private var sortOrder = [KeyPathComparator(\Endpoint.ipSortKey)]
    @State private var aliasTarget: Endpoint?
    @State private var aliasText = ""

    var body: some View {
        let traffic = state.session?.packets?.traffic ?? [:]
        let hosts = filtered.sorted(using: sortOrder)

        Table(hosts, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("IP", value: \.ipSortKey) { h in
                Text(h.ip).font(.body.monospaced())
            }
            .width(min: 110, ideal: 130)
            TableColumn("MAC", value: \.macAddress) { h in
                Text(h.macAddress).font(.body.monospaced()).foregroundStyle(.secondary)
            }
            .width(min: 130, ideal: 150)
            TableColumn("Nome", value: \.name) { h in
                HStack(spacing: 4) {
                    if !h.aliasName.isEmpty {
                        Text(h.aliasName).bold()
                    }
                    Text(h.name).foregroundStyle(h.aliasName.isEmpty ? .primary : .secondary)
                }
            }
            TableColumn("Vendor", value: \.vendorName)
            TableColumn("Traffico") { h in
                let t = traffic[h.ip]
                Text(t == nil ? "" : "↑\(Fmt.bytes(t?.sent)) ↓\(Fmt.bytes(t?.received))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .width(min: 120, ideal: 150)
            TableColumn("Visto", value: \.lastSeenDate) { h in
                Text(Fmt.ago(h.lastSeenDate)).foregroundStyle(.secondary)
            }
            .width(70)
        }
        .contextMenu(forSelectionType: Endpoint.ID.self) { ids in
            if let id = ids.first, let h = hosts.first(where: { $0.id == id }) {
                Button("Copia IP") { copyToPasteboard(h.ip) }
                Button("Copia MAC") { copyToPasteboard(h.macAddress) }
                Divider()
                Button("Imposta alias…") { aliasText = h.aliasName; aliasTarget = h }
            }
        }
        .searchable(text: $search, prompt: "Cerca IP, MAC, nome, vendor")
        .overlay {
            if (state.session?.lan?.hosts ?? []).isEmpty {
                EmptyHint(icon: "desktopcomputer", title: "Nessun host",
                          message: "Attiva net.recon e net.probe per scoprire i dispositivi della rete locale.")
            }
        }
        .inspector(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            if let h = (state.session?.lan?.hosts ?? []).first(where: { $0.id == selection }) {
                HostDetail(host: h)
                    .inspectorColumnWidth(min: 260, ideal: 300)
            } else {
                Text("Host non più presente").foregroundStyle(.secondary)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                ModuleToggle(module: "net.recon")
                ModuleToggle(module: "net.probe")
                Menu {
                    Button("CSV…") { Exporter.hosts(hosts, traffic: traffic, asJSON: false) }
                    Button("JSON…") { Exporter.hosts(hosts, traffic: traffic, asJSON: true) }
                } label: { Label("Esporta", systemImage: "square.and.arrow.up") }
                .disabled(hosts.isEmpty)
            }
        }
        .navigationTitle("Host LAN")
        .navigationSubtitle("\(hosts.count) host")
        .sheet(item: $aliasTarget) { h in
            VStack(alignment: .leading, spacing: 12) {
                Text("Alias per \(h.macAddress)").font(.headline)
                TextField("Alias", text: $aliasText).textFieldStyle(.roundedBorder).frame(width: 280)
                HStack {
                    Spacer()
                    Button("Annulla") { aliasTarget = nil }
                    Button("Salva") {
                        let mac = h.macAddress, name = aliasText
                        aliasTarget = nil
                        Task { await state.run("alias \(mac) \(name)") }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
    }

    private var filtered: [Endpoint] {
        let all = state.session?.lan?.hosts ?? []
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter {
            [$0.ip, $0.macAddress, $0.name, $0.vendorName, $0.aliasName].contains { $0.lowercased().contains(q) }
        }
    }
}

struct HostDetail: View {
    let host: Endpoint

    var body: some View {
        Form {
            Section("Host") {
                LabeledContent("IPv4", value: host.ip)
                if let v6 = host.ipv6, !v6.isEmpty { LabeledContent("IPv6", value: v6) }
                LabeledContent("MAC", value: host.macAddress)
                LabeledContent("Nome", value: host.name)
                LabeledContent("Alias", value: host.aliasName)
                LabeledContent("Vendor", value: host.vendorName)
                LabeledContent("Primo avvistamento", value: host.firstSeenDate.formatted(date: .abbreviated, time: .standard))
                LabeledContent("Ultimo avvistamento", value: host.lastSeenDate.formatted(date: .abbreviated, time: .standard))
            }
            if let values = host.meta?["values"], case .object(let dict) = values, !dict.isEmpty {
                Section("Metadati") {
                    ForEach(dict.keys.sorted(), id: \.self) { k in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(k).font(.caption).foregroundStyle(.secondary)
                            Text(dict[k]?.compact ?? "").font(.callout.monospaced()).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .textSelection(.enabled)
    }
}
