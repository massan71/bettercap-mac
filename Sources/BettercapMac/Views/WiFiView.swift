import SwiftUI

struct WiFiView: View {
    @Environment(AppState.self) private var state
    @State private var selection: WiFiStation.ID?
    @State private var sortOrder = [KeyPathComparator(\WiFiStation.rssiValue, order: .reverse)]
    @State private var search = ""

    var body: some View {
        let aps = filtered.sorted(using: sortOrder)
        VSplitView {
            HSplitView {
                apTable(aps)
                    .frame(minWidth: 420)
                WiFiRadar(aps: aps, selection: $selection)
                    .frame(minWidth: 320, minHeight: 300)
            }
            .frame(minHeight: 320)
            clientsPane
                .frame(minHeight: 140, idealHeight: 200)
        }
        .overlay {
            if (state.session?.wifi?.aps ?? []).isEmpty {
                EmptyHint(icon: "wifi", title: "Nessuna rete rilevata",
                          message: "Attiva wifi.recon. Su macOS serve un'interfaccia che supporti la modalità monitor (wifi.interface).")
                    .background(.background)
            }
        }
        .searchable(text: $search, prompt: "Cerca ESSID, BSSID, vendor")
        .toolbar {
            ToolbarItemGroup {
                ModuleToggle(module: "wifi.recon")
                Button { Exporter.wifi(aps) } label: { Label("Esporta CSV", systemImage: "square.and.arrow.up") }
                    .disabled(aps.isEmpty)
            }
        }
        .navigationTitle("WiFi")
        .navigationSubtitle("\(aps.count) access point")
    }

    private func apTable(_ aps: [WiFiStation]) -> some View {
        Table(aps, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("ESSID", value: \.essid) { ap in
                HStack(spacing: 6) {
                    Image(systemName: ap.isOpen ? "lock.open" : "lock.fill")
                        .foregroundStyle(ap.isOpen ? .red : .green)
                        .font(.caption)
                    Text(ap.essid).lineLimit(1)
                    if ap.hasHandshake {
                        Image(systemName: "key.fill").foregroundStyle(.orange).font(.caption)
                            .help("Handshake catturato")
                    }
                }
            }
            TableColumn("BSSID", value: \.bssid) { ap in
                Text(ap.bssid).font(.body.monospaced()).foregroundStyle(.secondary)
            }
            .width(min: 130, ideal: 145)
            TableColumn("Ch", value: \.channelValue) { ap in Text("\(ap.channelValue)").monospacedDigit() }
                .width(36)
            TableColumn("Segnale", value: \.rssiValue) { ap in RSSIBars(rssi: ap.rssiValue) }
                .width(80)
            TableColumn("Cifratura", value: \.enc) { ap in
                Text([ap.encryption, ap.cipher, ap.authentication].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " "))
                    .font(.caption)
            }
            TableColumn("Client", value: \.clientCount) { ap in Text("\(ap.clientCount)").monospacedDigit() }
                .width(46)
            TableColumn("Vendor", value: \.vendorName)
        }
        .contextMenu(forSelectionType: WiFiStation.ID.self) { ids in
            if let id = ids.first, let ap = aps.first(where: { $0.id == id }) {
                Button("Copia BSSID") { copyToPasteboard(ap.bssid) }
                Button("Copia ESSID") { copyToPasteboard(ap.essid) }
                Divider()
                Button("Blocca il canale \(ap.channelValue)") {
                    Task { await state.run("wifi.recon.channel \(ap.channelValue)") }
                }
                Button("Torna al channel hopping") {
                    Task { await state.run("wifi.recon.channel clear") }
                }
            }
        }
    }

    @ViewBuilder
    private var clientsPane: some View {
        let ap = (state.session?.wifi?.aps ?? []).first { $0.id == selection }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(ap.map { "Client di \($0.essid)" } ?? "Seleziona un access point per vederne i client")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Table(ap?.clients ?? []) {
                TableColumn("MAC") { c in Text(c.bssid).font(.body.monospaced()) }
                TableColumn("Vendor") { c in Text(c.vendorName) }
                TableColumn("Segnale") { c in RSSIBars(rssi: c.rssiValue) }
                TableColumn("Inviati") { c in Text(Fmt.bytes(c.sent)).monospacedDigit() }
                TableColumn("Ricevuti") { c in Text(Fmt.bytes(c.received)).monospacedDigit() }
                TableColumn("Visto") { c in Text(Fmt.ago(c.lastSeenDate)).foregroundStyle(.secondary) }
            }
        }
    }

    private var filtered: [WiFiStation] {
        let all = state.session?.wifi?.aps ?? []
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { [$0.essid, $0.bssid, $0.vendorName].contains { $0.lowercased().contains(q) } }
    }
}

/// Radar-style map: distance from the centre follows signal strength,
/// angle is stable per BSSID so points don't jump between refreshes.
struct WiFiRadar: View {
    let aps: [WiFiStation]
    @Binding var selection: WiFiStation.ID?

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height) - 40
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                // Rings
                ForEach(1...4, id: \.self) { i in
                    Circle()
                        .stroke(Color.secondary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: i == 4 ? [] : [3, 4]))
                        .frame(width: size * CGFloat(i) / 4, height: size * CGFloat(i) / 4)
                        .position(center)
                }
                ForEach([-40, -60, -80], id: \.self) { dbm in
                    Text("\(dbm) dBm").font(.system(size: 9)).foregroundStyle(.tertiary)
                        .position(x: center.x + radius(for: dbm, size: size) + 2, y: center.y - 6)
                }
                Image(systemName: "laptopcomputer").foregroundStyle(.tint).position(center)

                ForEach(aps) { ap in
                    let p = point(for: ap, center: center, size: size)
                    let selected = ap.id == selection
                    // clients orbit their AP
                    ForEach(Array((ap.clients ?? []).prefix(12).enumerated()), id: \.offset) { idx, _ in
                        let a = Double(idx) / Double(max(1, min(12, ap.clientCount))) * 2 * .pi
                        Circle().fill(Color.blue.opacity(selected ? 0.9 : 0.45)).frame(width: 4, height: 4)
                            .position(x: p.x + cos(a) * 12, y: p.y + sin(a) * 12)
                    }
                    Circle()
                        .fill(color(for: ap))
                        .frame(width: selected ? 14 : 10, height: selected ? 14 : 10)
                        .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: selected ? 2 : 0))
                        .shadow(color: color(for: ap).opacity(0.6), radius: selected ? 6 : 2)
                        .position(p)
                        .onTapGesture { selection = ap.id }
                        .help("\(ap.essid)\n\(ap.bssid)\nch \(ap.channelValue) · \(ap.rssiValue) dBm · \(ap.enc)")
                    if selected || aps.count <= 25 {
                        Text(ap.essid)
                            .font(.system(size: selected ? 11 : 9, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .primary : .secondary)
                            .lineLimit(1)
                            .position(x: p.x, y: p.y + 13)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.6), value: aps.map(\.rssiValue))
        }
        .overlay(alignment: .bottomLeading) {
            HStack(spacing: 10) {
                legend(.red, "Aperta")
                legend(.orange, "WEP")
                legend(.green, "WPA/WPA2/WPA3")
                legend(.blue, "Client")
            }
            .font(.caption2)
            .padding(8)
        }
        .background(.background.secondary)
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { Circle().fill(c).frame(width: 7, height: 7); Text(t).foregroundStyle(.secondary) }
    }

    private func radius(for rssi: Int, size: CGFloat) -> CGFloat {
        let clamped = Double(min(-25, max(-100, rssi)))
        let t = (clamped + 25) / -75 // 0 near … 1 far
        return CGFloat(0.08 + 0.92 * t) * size / 2
    }

    private func point(for ap: WiFiStation, center: CGPoint, size: CGFloat) -> CGPoint {
        var h: UInt64 = 1469598103934665603
        for b in ap.bssid.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let angle = Double(h % 3600) / 3600 * 2 * .pi
        let r = radius(for: ap.rssiValue, size: size)
        return CGPoint(x: center.x + CGFloat(cos(angle)) * r, y: center.y + CGFloat(sin(angle)) * r)
    }

    private func color(for ap: WiFiStation) -> Color {
        let e = ap.enc.uppercased()
        if ap.isOpen { return .red }
        if e.contains("WEP") { return .orange }
        return .green
    }
}

struct BLEView: View {
    @State private var scanner = BLEScanner.shared
    @State private var sortOrder = [KeyPathComparator(\NativeBLEDevice.rssi, order: .reverse)]
    @State private var selection: NativeBLEDevice.ID?
    @State private var search = ""

    var body: some View {
        let devices = filtered.sorted(using: sortOrder)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
                Text("Il modulo ble.recon di bettercap non è supportato su macOS: questa scansione usa direttamente il Bluetooth del Mac (CoreBluetooth). macOS non espone l'indirizzo MAC, ogni dispositivo ha un identificativo locale.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            if !scanner.stateText.isEmpty {
                Label(scanner.stateText, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.bottom, 8)
            }
            Divider()
            Table(devices, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Nome", value: \.displayName)
                TableColumn("Produttore", value: \.vendor)
                TableColumn("Segnale", value: \.rssi) { d in RSSIBars(rssi: d.rssi) }.width(80)
                TableColumn("Connettibile") { d in
                    Image(systemName: d.connectable ? "checkmark.circle.fill" : "minus.circle")
                        .foregroundStyle(d.connectable ? .green : .secondary)
                }
                .width(90)
                TableColumn("Servizi", value: \.servicesText) { d in
                    Text(d.servicesText).font(.caption.monospaced()).lineLimit(1)
                }
                TableColumn("Identificativo", value: \.identifier) { d in
                    Text(d.identifier).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
                TableColumn("Visto", value: \.lastSeen) { d in Text(Fmt.ago(d.lastSeen)).foregroundStyle(.secondary) }
                    .width(70)
            }
            .contextMenu(forSelectionType: NativeBLEDevice.ID.self) { ids in
                if let id = ids.first, let d = devices.first(where: { $0.id == id }) {
                    Button("Copia identificativo") { copyToPasteboard(d.identifier) }
                    if !d.manufacturerHex.isEmpty {
                        Button("Copia dati produttore") { copyToPasteboard(d.manufacturerHex) }
                    }
                }
            }
            .overlay {
                if devices.isEmpty && scanner.stateText.isEmpty {
                    EmptyHint(icon: "dot.radiowaves.left.and.right",
                              title: scanner.isScanning ? "Ricerca in corso…" : "Scansione ferma",
                              message: scanner.isScanning ? "I dispositivi Bluetooth LE vicini compariranno qui." : "Avvia la scansione per cercare dispositivi Bluetooth Low Energy.")
                }
            }
        }
        .searchable(text: $search, prompt: "Cerca nome, produttore, servizio")
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: Binding(get: { scanner.isScanning },
                                     set: { $0 ? scanner.start() : scanner.stop() })) {
                    Text("Scansione").font(.callout)
                }
                .toggleStyle(.switch).controlSize(.small)
                Button { Exporter.ble(devices) } label: { Label("Esporta CSV", systemImage: "square.and.arrow.up") }
                    .disabled(devices.isEmpty)
                Button { scanner.clear(); selection = nil } label: { Label("Svuota", systemImage: "trash") }
            }
        }
        .navigationTitle("Bluetooth LE")
        .navigationSubtitle("\(devices.count) dispositivi")
    }

    private var filtered: [NativeBLEDevice] {
        let all = scanner.sortedDevices
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { [$0.name, $0.vendor, $0.servicesText, $0.identifier].contains { $0.lowercased().contains(q) } }
    }
}
