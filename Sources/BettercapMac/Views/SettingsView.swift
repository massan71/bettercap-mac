import SwiftUI
import HelperShared

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("Generale", systemImage: "gearshape") }
            HelperSettings().tabItem { Label("Helper", systemImage: "lock.shield") }
            UpdateSettings().tabItem { Label("Aggiornamenti", systemImage: "arrow.down.circle") }
            ProfileSettings().tabItem { Label("Profili", systemImage: "network") }
        }
        .frame(width: 560, height: 460)
    }
}

struct GeneralSettings: View {
    @Environment(AppState.self) private var state
    @State private var notifier = Notifier.shared

    var body: some View {
        @Bindable var state = state
        @Bindable var notifier = notifier
        Form {
            Section("Notifiche") {
                Toggle("Nuovi host nella rete locale", isOn: $notifier.newHosts)
                Toggle("Nuove reti WiFi", isOn: $notifier.newNetworks)
                if notifier.authorizationDenied {
                    Text("Le notifiche sono disattivate per Bettercap in Impostazioni di Sistema › Notifiche.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Section {
                Toggle("Ferma bettercap quando chiudi l'app", isOn: $state.stopOnQuit)
            } footer: {
                Text("Con l'helper installato bettercap può restare attivo: alla riapertura l'app si ricollega da sola.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct HelperSettings: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Form {
            Section {
                LabeledContent("Stato") {
                    if state.helperInstalled {
                        if let info = state.helperInfo {
                            Label(info.running ? "Attivo, bettercap in esecuzione" : "Attivo", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Label("Installato ma non risponde", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    } else {
                        Text("Non installato").foregroundStyle(.secondary)
                    }
                }
                if let v = state.helperInfo?.bettercapVersion {
                    LabeledContent("Copia di bettercap", value: "v\(v)")
                }
                if state.helperInfo != nil, state.helperInfo?.version != HelperConstants.version {
                    Text("L'helper installato è di una versione diversa dell'app: reinstallalo.")
                        .font(.caption).foregroundStyle(.orange)
                }
                HStack {
                    if state.helperBusy { ProgressView().controlSize(.small) }
                    Spacer()
                    if state.helperInstalled {
                        Button("Rimuovi", role: .destructive) { Task { await state.uninstallHelper() } }
                        Button("Reinstalla") { Task { await state.installHelper() } }
                    } else {
                        Button("Installa helper") { Task { await state.installHelper() } }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .disabled(state.helperBusy)
                if let err = state.lastError, state.phase != .connected {
                    Text(err).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                }
            } footer: {
                Text("""
                L'helper è un piccolo servizio di sistema che avvia e ferma bettercap come root. Chiede la password una sola volta, all'installazione. \
                Accetta comandi solo dal tuo utente e usa una copia protetta di bettercap in /Library/Application Support/BettercapMac: \
                dopo aver aggiornato bettercap premi "Reinstalla" per aggiornarla.

                Nota: qualsiasi programma eseguito dal tuo utente potrà avviare bettercap come root senza password. \
                Se non ti va bene, non installarlo: l'app continuerà a chiedere la password a ogni avvio.
                """)
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { state.refreshHelperState() }
    }
}

struct UpdateSettings: View {
    @Environment(AppState.self) private var state
    @State private var app = AppUpdater.shared
    @State private var bc = BettercapUpdater.shared

    var body: some View {
        Form {
            Section("Bettercap per macOS") {
                LabeledContent("Versione", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                if app.available {
                    Toggle("Controlla automaticamente gli aggiornamenti", isOn: Binding(
                        get: { app.automaticChecks }, set: { app.automaticChecks = $0 }))
                    HStack { Spacer(); Button("Controlla ora") { app.checkForUpdates() } }
                } else {
                    Text("Gli aggiornamenti automatici funzionano solo dall'app installata.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                LabeledContent("Installata", value: bc.installedVersion.map { "v\($0)" } ?? "—")
                if let l = bc.latestVersion {
                    LabeledContent("Ultima su Homebrew") {
                        HStack {
                            Text("v\(l)")
                            if bc.updateAvailable {
                                Text("aggiornamento disponibile").font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                }
                if !bc.isBrewManaged {
                    Text(BettercapUpdater.brewBettercap == nil
                         ? "Il bettercap in uso non è installato con Homebrew. \"Installa con Homebrew\" lo installa e l'app passerà a usarlo."
                         : "Il bettercap in uso non è quello di Homebrew. Puoi passare a \(BettercapUpdater.brewBettercap!), che si aggiorna da qui.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    if bc.busy { ProgressView().controlSize(.small) }
                    if let m = bc.message { Text(m).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Controlla") { Task { await bc.refresh(binaryPath: state.launchOptions.binaryPath) } }
                    if !bc.isBrewManaged, let brewBin = BettercapUpdater.brewBettercap {
                        Button("Usa Homebrew") {
                            state.launchOptions.binaryPath = brewBin
                            Task { await bc.refresh(binaryPath: brewBin) }
                        }
                    }
                    Button(BettercapUpdater.brewBettercap == nil ? "Installa con Homebrew" : "Aggiorna bettercap") {
                        Task { await upgradeBettercap() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(bc.busy || BettercapUpdater.brewPath == nil)
                }
                if !bc.output.isEmpty {
                    ScrollView {
                        Text(bc.output).font(.caption.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 90)
                }
            } header: {
                Text("bettercap")
            } footer: {
                Text("I caplet si aggiornano dalla sezione Caplet, con bettercap avviato.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await bc.refresh(binaryPath: state.launchOptions.binaryPath) }
    }

    private func upgradeBettercap() async {
        guard await bc.upgrade() else { return }
        if let brewBin = BettercapUpdater.brewBettercap, !bc.isBrewManaged {
            state.launchOptions.binaryPath = brewBin
        }
        await bc.refresh(binaryPath: state.launchOptions.binaryPath)
        // The helper runs its own protected copy, which has to be refreshed.
        if state.helperInstalled {
            bc.message = "bettercap aggiornato: aggiorno la copia dell'helper…"
            await state.installHelper()
            bc.message = state.lastError == nil ? "bettercap e helper aggiornati." : "bettercap aggiornato, helper non aggiornato."
        }
        if state.phase == .connected {
            bc.message = (bc.message ?? "") + " Riavvia bettercap per usare la nuova versione."
        }
    }
}

struct ProfileSettings: View {
    @State private var store = ProfileStore.shared

    var body: some View {
        Form {
            Section {
                if store.profiles.isEmpty {
                    Text("Nessun profilo. Salvane uno dalla schermata di avvio: verrà applicato ogni volta che avvii bettercap su quella rete.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.profiles) { p in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).bold()
                            Text("gateway \(p.gatewayIP) · \(p.gatewayMAC)").font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text([p.interface.isEmpty ? "interfaccia automatica" : p.interface,
                                  "porta \(p.port)",
                                  p.startupCommands.replacingOccurrences(of: "\n", with: "; ")]
                                .joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        if p.gatewayMAC == store.current?.gatewayMAC {
                            Text("rete attuale").font(.caption).foregroundStyle(.tint)
                        }
                        Button(role: .destructive) { store.delete(p) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
            } footer: {
                Text("Le reti sono riconosciute dall'indirizzo MAC del gateway.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await store.refresh() }
    }
}
