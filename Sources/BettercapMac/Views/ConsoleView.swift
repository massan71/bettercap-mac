import SwiftUI

struct ConsoleView: View {
    @Environment(AppState.self) private var state
    @State private var input = ""
    @State private var historyIndex: Int?
    @State private var running = false
    @FocusState private var focused: Bool

    private let quick = ["help", "active", "net.show", "get *", "caplets.show", "events.show 20"]

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if state.console.isEmpty {
                            Text("Scrivi un comando bettercap qui sotto (es. help, net.probe on, set arp.spoof.targets 192.168.1.10).")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(state.console) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text("›").foregroundStyle(.tint).bold()
                                    Text(entry.command).bold()
                                    Spacer()
                                    Text(Fmt.clock(entry.date)).font(.caption2).foregroundStyle(.tertiary)
                                }
                                if !entry.output.isEmpty {
                                    Text(entry.output.trimmingCharacters(in: .newlines))
                                        .foregroundStyle(entry.isError ? .red : .primary)
                                        .textSelection(.enabled)
                                }
                            }
                            .font(.system(.callout, design: .monospaced))
                            .id(entry.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                }
                .onChange(of: state.console.count) {
                    if let last = state.console.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            .background(.background)

            Divider()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(quick, id: \.self) { q in
                        Button(q) { submit(q) }.controlSize(.small)
                    }
                    Button("Pulisci console") { state.console = [] }.controlSize(.small)
                }
                .padding(.horizontal, 12).padding(.top, 8)
            }

            HStack(spacing: 8) {
                Text("bettercap ›").font(.system(.body, design: .monospaced)).foregroundStyle(.tint)
                TextField("comando", text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(.body, design: .monospaced))
                    .focused($focused)
                    .onSubmit { submit(input) }
                    .onKeyPress(.upArrow) { navigate(-1); return .handled }
                    .onKeyPress(.downArrow) { navigate(1); return .handled }
                if running { ProgressView().controlSize(.small) }
                Button("Invia") { submit(input) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(12)
        }
        .navigationTitle("Console")
        .onAppear { focused = true }
    }

    private func submit(_ text: String) {
        let cmd = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        input = ""
        historyIndex = nil
        running = true
        Task {
            await state.run(cmd)
            running = false
            focused = true
        }
    }

    private func navigate(_ delta: Int) {
        let h = state.commandHistory
        guard !h.isEmpty else { return }
        var i = (historyIndex ?? h.count) + delta
        if i >= h.count { historyIndex = nil; input = ""; return }
        i = max(0, i)
        historyIndex = i
        input = h[i]
    }
}
