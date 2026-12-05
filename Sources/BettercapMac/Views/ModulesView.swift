import SwiftUI

struct ModulesView: View {
    @Environment(AppState.self) private var state
    @State private var selection: String?
    @State private var search = ""
    @State private var onlyRunning = false

    var body: some View {
        HSplitView {
            List(selection: $selection) {
                ForEach(modules) { m in
                    HStack {
                        Circle().fill(m.isRunning ? Color.green : Color.secondary.opacity(0.3)).frame(width: 8, height: 8)
                        Text(m.name).font(.body.monospaced())
                        Spacer()
                    }
                    .tag(m.name)
                }
            }
            .frame(minWidth: 220, idealWidth: 250, maxWidth: 320)
            .safeAreaInset(edge: .top) {
                VStack(spacing: 6) {
                    TextField("Filtra moduli", text: $search).textFieldStyle(.roundedBorder)
                    Toggle("Solo attivi", isOn: $onlyRunning).toggleStyle(.checkbox).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(8)
            }

            Group {
                if let name = selection, let m = state.session?.module(name) {
                    ModuleDetail(module: m).id(name)
                } else {
                    EmptyHint(icon: "puzzlepiece.extension", title: "Seleziona un modulo",
                              message: "Accendi, spegni e configura i moduli di bettercap.")
                }
            }
            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Moduli")
    }

    private var modules: [Module] {
        let all = (state.session?.modules ?? []).sorted { $0.name < $1.name }
        let q = search.lowercased()
        return all.filter { (!onlyRunning || $0.isRunning) && (q.isEmpty || $0.name.contains(q) || ($0.description ?? "").lowercased().contains(q)) }
    }
}

struct ModuleDetail: View {
    @Environment(AppState.self) private var state
    let module: Module
    @State private var edits: [String: String] = [:]
    @State private var busy = false

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(module.name).font(.title2.monospaced().bold())
                        Text(module.description ?? "").foregroundStyle(.secondary)
                        if let a = module.author, !a.isEmpty {
                            Text(a).font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    Spacer()
                    ModuleToggle(module: module.name, label: module.isRunning ? "Attivo" : "Spento")
                }
            }

            if !module.sortedParams.isEmpty {
                Section {
                    ForEach(module.sortedParams) { p in
                        ParamRow(param: p, current: state.param(p.name), edit: binding(for: p))
                    }
                } header: {
                    HStack {
                        Text("Parametri")
                        Spacer()
                        if !edits.isEmpty {
                            Button("Annulla") { edits = [:] }
                            Button(module.isRunning ? "Applica e riavvia" : "Applica") {
                                let pending = edits
                                busy = true
                                Task {
                                    await state.apply(params: pending, restart: module.name)
                                    edits = [:]
                                    busy = false
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(busy)
                        }
                    }
                }
            }

            if let handlers = module.handlers, !handlers.isEmpty {
                Section("Comandi") {
                    ForEach(handlers) { h in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(h.name).font(.callout.monospaced().bold())
                                Text(h.description ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !h.name.contains(" ") || h.name.hasSuffix(" on") || h.name.hasSuffix(" off") {
                                Button("Esegui") { Task { await state.run(h.name) } }
                                    .controlSize(.small)
                            } else {
                                Button("Copia") { copyToPasteboard(h.name) }
                                    .controlSize(.small)
                            }
                        }
                    }
                }
            }

            if let st = module.state, !st.isEmpty {
                Section("Stato") {
                    ForEach(st.keys.sorted(), id: \.self) { k in
                        LabeledContent(k) {
                            Text(st[k]?.compact ?? "").font(.caption.monospaced()).lineLimit(4).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func binding(for p: ModuleParam) -> Binding<String> {
        Binding(
            get: { edits[p.name] ?? state.param(p.name) },
            set: { v in
                if v == state.param(p.name) { edits.removeValue(forKey: p.name) } else { edits[p.name] = v }
            })
    }
}

struct ParamRow: View {
    let param: ModuleParam
    let current: String
    @Binding var edit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(param.name).font(.callout.monospaced())
                if edit != current {
                    Circle().fill(.orange).frame(width: 6, height: 6).help("Modificato, non ancora applicato")
                }
                Spacer()
                if param.isBool {
                    Toggle("", isOn: Binding(get: { edit.lowercased() == "true" }, set: { edit = $0 ? "true" : "false" }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                } else {
                    TextField("", text: $edit, prompt: Text(param.defaultValue ?? ""))
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                        .frame(maxWidth: 300)
                }
            }
            Text(param.description ?? "").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
