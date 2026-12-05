import SwiftUI

struct EventsView: View {
    @Environment(AppState.self) private var state
    @State private var search = ""
    @State private var category = "tutti"
    @State private var hideSniff = true
    @State private var selection: BCEvent.ID?
    @State private var follow = true

    var body: some View {
        @Bindable var state = state
        let rows = filtered
        VSplitView {
            ScrollViewReader { proxy in
                Table(rows, selection: $selection) {
                    TableColumn("Ora") { e in
                        Text(Fmt.clock(e.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .width(64)
                    TableColumn("Tipo") { e in TagPill(tag: e.tag, level: e.logLevel) }
                        .width(min: 120, ideal: 170)
                    TableColumn("Dettagli") { e in
                        Text(e.summary).lineLimit(1).font(.callout)
                    }
                }
                .onChange(of: rows.count) {
                    if follow, let last = rows.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .frame(minHeight: 250)

            if let e = state.events.first(where: { $0.id == selection }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            TagPill(tag: e.tag, level: e.logLevel)
                            Text(e.date?.formatted(date: .abbreviated, time: .standard) ?? "").foregroundStyle(.secondary)
                            Spacer()
                            Button("Copia JSON") { copyToPasteboard(e.data?.pretty ?? "") }.controlSize(.small)
                        }
                        Text(e.data?.pretty ?? "").font(.caption.monospaced()).textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                .frame(minHeight: 120, idealHeight: 220)
            }
        }
        .searchable(text: $search, prompt: "Filtra eventi")
        .toolbar {
            ToolbarItemGroup {
                Picker("Categoria", selection: $category) {
                    Text("Tutte le categorie").tag("tutti")
                    Divider()
                    ForEach(categories, id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 180)
                Toggle(isOn: $hideSniff) { Label("Nascondi sniffer", systemImage: "eye.slash") }
                    .help("Nasconde gli eventi net.sniff.* (visibili nella sezione Sniffer)")
                Toggle(isOn: $follow) { Label("Segui", systemImage: "arrow.down.to.line") }
                    .help("Scorri automaticamente agli ultimi eventi")
                Toggle(isOn: $state.eventsPaused) { Label("Pausa", systemImage: "pause.fill") }
                Button { Exporter.events(rows) } label: { Label("Esporta JSON", systemImage: "square.and.arrow.up") }
                    .disabled(rows.isEmpty)
                Button { state.clearEvents(); selection = nil } label: { Label("Svuota", systemImage: "trash") }
            }
        }
        .overlay {
            if state.events.isEmpty {
                EmptyHint(icon: "list.bullet.rectangle", title: "Nessun evento",
                          message: "Gli eventi di bettercap appariranno qui in tempo reale.")
            }
        }
        .navigationTitle("Eventi")
        .navigationSubtitle("\(rows.count) di \(state.events.count)")
    }

    private var categories: [String] {
        Array(Set(state.events.map(\.category))).sorted()
    }

    private var filtered: [BCEvent] {
        let q = search.lowercased()
        return state.events.filter { e in
            (!hideSniff || !e.isSniff)
                && (category == "tutti" || e.category == category)
                && (q.isEmpty || e.tag.contains(q) || e.summary.lowercased().contains(q))
        }
    }
}

struct TagPill: View {
    let tag: String
    var level: Int? = nil

    var body: some View {
        Text(tag)
            .font(.caption.monospaced())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        if let level {
            // islazy/log: DEBUG=0 INFO=1 IMPORTANT=2 WARNING=3 ERROR=4 FATAL=5
            switch level {
            case 3: return .orange
            case 4, 5: return .red
            case 0: return .gray
            default: return .secondary
            }
        }
        if tag.hasPrefix("endpoint.new") || tag.hasSuffix(".new") { return .green }
        if tag.hasSuffix(".lost") { return .orange }
        if tag.hasPrefix("net.sniff") { return .purple }
        if tag.hasPrefix("wifi") { return .blue }
        if tag.hasPrefix("ble") { return .teal }
        if tag.hasPrefix("mod.") { return .indigo }
        return .secondary
    }
}
