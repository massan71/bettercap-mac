import Foundation
import Observation
import AppKit
import HelperShared

enum ConnectionPhase: Equatable {
    case disconnected
    case launching
    case connecting
    case connected
}

@MainActor
@Observable
final class AppState {
    static let shared = AppState()

    // Connection
    var phase: ConnectionPhase = .disconnected
    var lastError: String?
    var statusMessage: String = ""
    var streamStatus: String = ""
    private(set) var client: APIClient?
    /// pid of the bettercap process started by this app (nil in "connect" mode).
    var launchedPID: Int32?
    /// True when bettercap was started through the privileged helper.
    var usingHelper = false
    var helperInstalled = HelperClient.isInstalled
    var helperInfo: HelperResponse?
    var helperBusy = false
    var attachedAt = Date.distantPast
    /// Profile applied at the last launch, if any.
    var activeProfileName: String?

    // Data
    var session: BCSession?
    var lastPoll: Date?
    var events: [BCEvent] = []
    var sniffs: [SniffRecord] = []
    var console: [ConsoleEntry] = []
    var commandHistory: [String] = []
    var eventsPaused = false
    var processLog: String = ""

    // Persisted settings
    var launchOptions: LaunchOptions {
        didSet { save(launchOptions, key: "launchOptions") }
    }
    var stopOnQuit: Bool = UserDefaults.standard.object(forKey: "stopOnQuit") as? Bool ?? true {
        didSet { UserDefaults.standard.set(stopOnQuit, forKey: "stopOnQuit") }
    }
    var connectConfig: ConnectionConfig {
        didSet {
            var copy = connectConfig
            Keychain.save(copy.password, account: "\(copy.username)@\(copy.host):\(copy.port)")
            copy.password = ""
            save(copy, key: "connectConfig")
        }
    }

    private let stream = EventStream()
    private var pollTask: Task<Void, Never>?
    private let maxEvents = 5000

    init() {
        launchOptions = Self.load(LaunchOptions.self, key: "launchOptions") ?? LaunchOptions()
        var cfg = Self.load(ConnectionConfig.self, key: "connectConfig") ?? ConnectionConfig()
        if let pw = Keychain.load(account: "\(cfg.username)@\(cfg.host):\(cfg.port)") { cfg.password = pw }
        connectConfig = cfg
        if !FileManager.default.isExecutableFile(atPath: launchOptions.binaryPath) {
            launchOptions.binaryPath = Launcher.defaultBinaryPath()
        }

        stream.onEvents = { [weak self] evs in self?.ingest(evs) }
        stream.onStatus = { [weak self] s in self?.streamStatus = s }
    }

    // MARK: - Lifecycle

    func launch() async {
        lastError = nil
        phase = .launching
        let profiles = ProfileStore.shared
        await profiles.refresh()
        if profiles.autoApply, let p = profiles.matching {
            launchOptions.apply(p)
            activeProfileName = p.name
        } else {
            activeProfileName = nil
        }
        let opts = effectiveLaunchOptions(network: profiles.current)
        if helperInstalled {
            await launchViaHelper(opts)
            return
        }
        statusMessage = "In attesa dell'autorizzazione amministratore…"
        let creds = ConnectionConfig(host: "127.0.0.1", port: launchOptions.port,
                                     username: "bcmac", password: Launcher.randomSecret())
        do {
            let pid = try await Launcher.launch(opts, credentials: creds)
            launchedPID = pid
            usingHelper = false
            statusMessage = "bettercap avviato (pid \(pid)), attendo l'API…"
            let c = APIClient(config: creds)
            var ok = false
            for _ in 0..<40 {
                if !Launcher.isAlive(pid) { break }
                if (try? await c.fetchSession()) != nil { ok = true; break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard ok else {
                let tail = Launcher.logTail(maxBytes: 4000)
                if Launcher.isAlive(pid) { _ = try? await c.run("exit", timeout: 3) }
                launchedPID = nil
                fail("bettercap non risponde sull'API REST.\n\n\(tail)")
                return
            }
            await attach(c)
        } catch LaunchError.cancelled {
            phase = .disconnected
            statusMessage = ""
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// bettercap's mDNS discovery can overwrite the name of its own network interface with
    /// the Mac's host name ("MacBook-Air.local."), after which net.sniff fails with
    /// "No Such Device". Pinning net.sniff.interface to the real interface avoids it.
    private func effectiveLaunchOptions(network: CurrentNetwork?) -> LaunchOptions {
        var opts = launchOptions
        let iface = opts.interface.trimmingCharacters(in: .whitespaces).isEmpty
            ? (network?.interface ?? "") : opts.interface.trimmingCharacters(in: .whitespaces)
        if !iface.isEmpty, !opts.startupCommands.contains("net.sniff.interface") {
            opts.startupCommands = "set net.sniff.interface \(iface)\n" + opts.startupCommands
        }
        return opts
    }

    private func launchViaHelper(_ opts: LaunchOptions) async {
        statusMessage = "Avvio di bettercap tramite l'helper…"
        let cmds = opts.startupCommands
            .split(whereSeparator: { $0 == "\n" || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !Self.isUnsupportedBLE($0) }
        // The helper refuses commands outside its allowlist; say which one before trying.
        if let bad = CommandPolicy.firstRejected(cmds) {
            fail(bad.command.isEmpty
                ? "Comandi di avvio non validi: \(bad.reason)."
                : "L'helper privilegiato non accetta il comando di avvio \"\(bad.command)\" (\(bad.reason)).\n\nEseguilo dalla Console dopo l'avvio, oppure rimuovi l'helper per avviare bettercap con la password di amministratore.")
            return
        }
        do {
            let r = try await HelperClient.send(HelperRequest(
                op: .start, interface: opts.interface, port: opts.port, commands: cmds))
            helperInfo = r
            guard await attachToHelper(r, waitSeconds: 20) else {
                _ = try? await HelperClient.send(HelperRequest(op: .stop))
                fail("bettercap non risponde sull'API REST.\n\n\(String(HelperClient.bettercapLogTail.suffix(4000)))")
                return
            }
        } catch HelperError.unreachable {
            fail("L'helper privilegiato è installato ma non risponde. Reinstallalo dalle Impostazioni (⌘,), oppure rimuovilo per tornare alla richiesta della password.")
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// Attaches to a bettercap the helper is running. Returns false if its API never answers.
    @discardableResult
    func attachToHelper(_ r: HelperResponse, waitSeconds: Int) async -> Bool {
        guard r.running, let port = r.port, let user = r.username, let pass = r.password else { return false }
        let c = APIClient(config: ConnectionConfig(host: "127.0.0.1", port: port, username: user, password: pass))
        for _ in 0..<(waitSeconds * 2) {
            if (try? await c.fetchSession()) != nil {
                launchedPID = r.pid
                usingHelper = true
                await attach(c)
                return true
            }
            if let st = await HelperClient.status(), !st.running { return false }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return false
    }

    /// On app start: reattach to a bettercap left running by the helper.
    func restoreHelperSession() async {
        refreshHelperState()
        guard helperInstalled, phase == .disconnected, let st = await HelperClient.status() else { return }
        helperInfo = st
        if st.running {
            phase = .connecting
            statusMessage = "Mi ricollego a bettercap…"
            if !(await attachToHelper(st, waitSeconds: 5)) { phase = .disconnected; statusMessage = "" }
        }
    }

    func refreshHelperState() {
        helperInstalled = HelperClient.isInstalled
        Task {
            helperInfo = helperInstalled ? await HelperClient.status() : nil
        }
    }

    func installHelper() async {
        helperBusy = true
        defer { helperBusy = false }
        do {
            try await HelperClient.install(bettercapPath: launchOptions.binaryPath)
            lastError = nil
        } catch LaunchError.cancelled {
        } catch {
            lastError = error.localizedDescription
        }
        refreshHelperState()
    }

    func uninstallHelper() async {
        helperBusy = true
        defer { helperBusy = false }
        if usingHelper, phase == .connected { await stopBettercap() }
        do { try await HelperClient.uninstall() } catch LaunchError.cancelled {} catch {
            lastError = error.localizedDescription
        }
        refreshHelperState()
    }

    func connect() async {
        lastError = nil
        phase = .connecting
        statusMessage = "Connessione a \(connectConfig.host):\(connectConfig.port)…"
        let c = APIClient(config: connectConfig)
        do {
            _ = try await c.fetchSession()
            await attach(c)
        } catch {
            fail("Impossibile collegarsi: \(error.localizedDescription)")
        }
    }

    private func attach(_ c: APIClient) async {
        client = c
        attachedAt = Date()
        events = []
        sniffs = []
        await refresh()
        let ws = session?.envValue("api.rest.websocket") == "true"
        stream.start(client: c, websocket: ws)
        phase = .connected
        statusMessage = ""
        startPolling()
    }

    private func fail(_ msg: String) {
        phase = .disconnected
        statusMessage = ""
        lastError = msg
    }

    /// Detaches from bettercap without stopping it.
    func disconnect() {
        pollTask?.cancel()
        pollTask = nil
        stream.stop()
        client = nil
        session = nil
        phase = .disconnected
    }

    /// Stops bettercap (only meaningful when this app launched it, but works on any instance).
    func stopBettercap() async {
        guard let c = client else { return }
        if usingHelper {
            disconnect()
            _ = try? await HelperClient.send(HelperRequest(op: .stop))
            launchedPID = nil
            usingHelper = false
            return
        }
        let pid = launchedPID
        _ = try? await c.run("exit", timeout: 4)
        disconnect()
        if let pid {
            for _ in 0..<10 where Launcher.isAlive(pid) {
                try? await Task.sleep(for: .milliseconds(300))
            }
            if Launcher.isAlive(pid) {
                do { try await Launcher.forceKill(pid: pid) } catch {
                    lastError = "bettercap (pid \(pid)) è ancora attivo: \(error.localizedDescription)"
                }
            }
        }
        launchedPID = nil
    }

    /// Called on app termination.
    func shutdownSync() {
        if launchedPID != nil, stopOnQuit || !usingHelper, let c = client {
            c.runSync("exit")
        }
    }

    // MARK: - Polling

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                guard let self, !Task.isCancelled else { return }
                if await self.refresh() { failures = 0 } else { failures += 1 }
                if failures >= 5 {
                    let pid = self.launchedPID
                    self.disconnect()
                    if self.usingHelper {
                        self.launchedPID = nil
                        self.usingHelper = false
                        self.lastError = "bettercap è terminato.\n\n\(String(HelperClient.bettercapLogTail.suffix(3000)))"
                    } else if let pid, !Launcher.isAlive(pid) {
                        self.launchedPID = nil
                        self.lastError = "bettercap è terminato.\n\n\(Launcher.logTail(maxBytes: 3000))"
                    } else {
                        self.lastError = "Connessione a bettercap persa."
                    }
                    return
                }
            }
        }
    }

    @discardableResult
    func refresh() async -> Bool {
        guard let c = client else { return false }
        do {
            session = try await c.fetchSession()
            lastPoll = Date()
            if launchedPID != nil { processLog = usingHelper ? HelperClient.bettercapLogTail : Launcher.logTail() }
            return true
        } catch {
            if error is DecodingError { lastError = "Errore di decodifica: \(error)" }
            return false
        }
    }

    // MARK: - Events

    private func ingest(_ evs: [BCEvent]) {
        guard !eventsPaused else { return }
        for e in evs where e.isSniff { sniffs.append(SniffRecord(e)) }
        Notifier.shared.handle(evs, since: attachedAt)
        events.append(contentsOf: evs)
        if events.count > maxEvents { events.removeFirst(events.count - maxEvents) }
        if sniffs.count > maxEvents { sniffs.removeFirst(sniffs.count - maxEvents) }
    }

    func clearEvents() { events = [] }
    func clearSniffs() { sniffs = [] }

    // MARK: - Commands

    /// Runs a command; output goes to the console when `log` is true.
    @discardableResult
    func run(_ command: String, log: Bool = true) async -> (ok: Bool, output: String) {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, let c = client else { return (false, "") }
        // bettercap's BLE module hangs on macOS and leaves the session's stdout
        // captured by the API, so never send it there.
        if Self.isUnsupportedBLE(cmd) {
            let msg = "I comandi ble.* di bettercap non sono supportati su macOS e bloccherebbero la sessione. Usa la sezione Bluetooth LE, che scansiona con il Bluetooth del Mac."
            if log { console.append(ConsoleEntry(command: cmd, output: msg, isError: true)) } else { lastError = msg }
            return (false, msg)
        }
        if log {
            if commandHistory.last != cmd { commandHistory.append(cmd) }
        }
        do {
            let out = try await c.run(cmd)
            if log { console.append(ConsoleEntry(command: cmd, output: Fmt.stripANSI(out), isError: false)) }
            await refresh()
            return (true, out)
        } catch {
            let msg = error.localizedDescription
            if log { console.append(ConsoleEntry(command: cmd, output: msg, isError: true)) }
            else { lastError = "\(cmd): \(msg)" }
            await refresh()
            return (false, msg)
        }
    }

    static func isUnsupportedBLE(_ cmd: String) -> Bool {
        cmd.split(separator: ";").contains { part in
            let c = part.trimmingCharacters(in: .whitespaces).lowercased()
            return c.hasPrefix("ble.recon") || c.hasPrefix("ble.enum") || c.hasPrefix("ble.write")
        }
    }

    func setModule(_ name: String, running: Bool) async {
        await run("\(name) \(running ? "on" : "off")", log: true)
    }

    func setParam(_ name: String, _ value: String) async {
        let v = value.trimmingCharacters(in: .whitespaces)
        await run(v.isEmpty ? "set \(name) \"\"" : "set \(name) \(v)", log: true)
    }

    /// Applies parameters and restarts the module if it was running, so new values take effect.
    func apply(params: [String: String], restart module: String) async {
        for (k, v) in params.sorted(by: { $0.key < $1.key }) {
            await setParam(k, v)
        }
        if session?.isRunning(module) == true {
            await run("\(module) off", log: true)
            await run("\(module) on", log: true)
        }
    }

    // MARK: - Persistence helpers

    private func save<T: Encodable>(_ v: T, key: String) {
        if let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: key) }
    }

    private static func load<T: Decodable>(_ t: T.Type, key: String) -> T? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(t, from: d)
    }

    // MARK: - Derived

    var paramValues: [String: String] { session?.env?.data ?? [:] }
    func param(_ name: String) -> String { paramValues[name] ?? "" }
}
