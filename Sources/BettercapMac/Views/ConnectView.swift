import SwiftUI
import UniformTypeIdentifiers

struct ConnectView: View {
    @Environment(AppState.self) private var state
    @State private var mode = 0
    @State private var pickBinary = false

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(.tint)
                Text("Bettercap").font(.largeTitle.bold())
                Text("Interfaccia nativa per macOS").foregroundStyle(.secondary)
            }
            .padding(.top, 36)
            .padding(.bottom, 20)

            Picker("", selection: $mode) {
                Text("Avvia bettercap").tag(0)
                Text("Collegati a un'istanza").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 360)
            .padding(.bottom, 12)

            Form {
                if mode == 0 { launchForm } else { connectForm }
            }
            .formStyle(.grouped)
            .frame(width: 560)
            .fixedSize(horizontal: false, vertical: true)
            .disabled(busy)

            if busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(state.statusMessage).foregroundStyle(.secondary)
                }
                .padding(.top, 8)
            }

            if let err = state.lastError {
                ScrollView {
                    Text(err)
                        .font(.callout.monospaced())
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(width: 560, height: 140)
                .background(.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                .padding(.top, 8)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fileImporter(isPresented: $pickBinary, allowedContentTypes: [.unixExecutable, .item]) { result in
            if case .success(let url) = result { state.launchOptions.binaryPath = url.path }
        }
    }

    private var busy: Bool { state.phase == .launching || state.phase == .connecting }

    @ViewBuilder
    private var launchForm: some View {
        @Bindable var state = state
        Section {
            LabeledContent("Binario") {
                HStack {
                    TextField("", text: $state.launchOptions.binaryPath)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                    Button("Scegli…") { pickBinary = true }
                }
            }
            TextField("Interfaccia", text: $state.launchOptions.interface, prompt: Text("automatica (es. en0)"))
            TextField("Porta API", value: $state.launchOptions.port, format: .number.grouping(.never))
            VStack(alignment: .leading, spacing: 4) {
                Text("Comandi all'avvio")
                TextEditor(text: $state.launchOptions.startupCommands)
                    .font(.callout.monospaced())
                    .frame(height: 60)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
                Text("Uno per riga, eseguiti dopo l'avvio dell'API.").font(.caption).foregroundStyle(.secondary)
            }
        } footer: {
            Text("bettercap verrà avviato come root: macOS chiederà la password di amministratore. L'API REST ascolta solo su 127.0.0.1 con credenziali casuali generate a ogni avvio.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section {
            HStack {
                Spacer()
                Button {
                    Task { await state.launch() }
                } label: {
                    Label("Avvia bettercap", systemImage: "play.fill").frame(minWidth: 160)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder
    private var connectForm: some View {
        @Bindable var state = state
        Section {
            TextField("Host", text: $state.connectConfig.host)
            TextField("Porta", value: $state.connectConfig.port, format: .number.grouping(.never))
            TextField("Utente", text: $state.connectConfig.username)
            SecureField("Password", text: $state.connectConfig.password)
        } footer: {
            Text("Per un bettercap avviato da Terminale, ad esempio:\nsudo ./bettercap -eval \"set api.rest.username user; set api.rest.password pass; api.rest on\"")
                .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
        Section {
            HStack {
                Spacer()
                Button {
                    Task { await state.connect() }
                } label: {
                    Label("Collegati", systemImage: "link").frame(minWidth: 160)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}
