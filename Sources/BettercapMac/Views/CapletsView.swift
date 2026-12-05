import SwiftUI

struct CapletsView: View {
    @Environment(AppState.self) private var state
    @State private var selection: Caplet.ID?
    @State private var search = ""
    @State private var args = ""
    @State private var busy = false
    @State private var lastOutput: String?

    var body: some View {
        let caplets = filtered
        HSplitView {
            List(selection: $selection) {
                ForEach(groups(caplets), id: \.0) { group, items in
                    Section(group.isEmpty ? "Generali" : group) {
                        ForEach(items) { c in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(c.name.split(separator: "/").last.map(String.init) ?? c.name).font(.body.monospaced())
                                Text("\(c.code?.count ?? 0) righe").font(.caption2).foregroundStyle(.secondary)
                            }
                            .tag(c.id)
                        }
                    }
                }
            }
            .frame(minWidth: 230, idealWidth: 270, maxWidth: 340)
            .searchable(text: $search, placement: .sidebar, prompt: "Cerca caplet")

            detail
                .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay {
            if (state.session?.caplets ?? []).isEmpty {
                EmptyHint(icon: "doc.text.magnifyingglass", title: "Nessun caplet",
                          message: "Scarica i caplet ufficiali con \"Aggiorna caplet\" nella barra degli strumenti.")
            }
        }
        .toolbar {
            ToolbarItemGroup {
                if busy { ProgressView().controlSize(.small) }
                Button {
                    busy = true
                    Task {
                        let r = await state.run("caplets.update")
                        lastOutput = r.ok ? "Caplet aggiornati." : r.output
                        busy = false
                    }
                } label: { Label("Aggiorna caplet", systemImage: "arrow.down.circle") }
                .help("Scarica l'ultima versione dei caplet ufficiali (caplets.update)")
            }
        }
        .navigationTitle("Caplet")
        .navigationSubtitle("\(caplets.count) caplet")
    }

    @ViewBuilder
    private var detail: some View {
        if let c = state.session?.caplets?.first(where: { $0.id == selection }) {
            VStack(alignment: .leading, spacing: 10) {
                Text(c.name).font(.title3.monospaced().bold())
                if let p = c.path { Text(p).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled) }
                HStack {
                    TextField("Argomenti (opzionali)", text: $args).textFieldStyle(.roundedBorder).frame(maxWidth: 280)
                    Button {
                        let cmd = ([c.name] + (args.isEmpty ? [] : [args])).joined(separator: " ")
                        busy = true
                        Task {
                            let r = await state.run(cmd)
                            lastOutput = r.ok ? "Caplet \(c.name) avviato. L'output è nella Console." : r.output
                            busy = false
                        }
                    } label: { Label("Esegui", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                    Button("Copia") { copyToPasteboard((c.code ?? []).joined(separator: "\n")) }
                }
                if let out = lastOutput {
                    Text(out).font(.caption).foregroundStyle(.secondary)
                }
                ScrollView([.vertical, .horizontal]) {
                    Text((c.code ?? []).joined(separator: "\n"))
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(16)
        } else {
            EmptyHint(icon: "doc.text", title: "Seleziona un caplet",
                      message: "Vedi il codice ed eseguilo nella sessione bettercap.")
        }
    }

    private var filtered: [Caplet] {
        let all = (state.session?.caplets ?? []).sorted { $0.name < $1.name }
        let q = search.lowercased()
        return q.isEmpty ? all : all.filter { $0.name.lowercased().contains(q) }
    }

    private func groups(_ items: [Caplet]) -> [(String, [Caplet])] {
        Dictionary(grouping: items, by: \.folder).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
}
