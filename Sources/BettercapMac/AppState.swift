import Foundation
import Observation
import AppKit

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
        statusMessage = "In attesa dell'autorizzazione amministratore…"
        let creds = ConnectionConfig(host: "127.0.0.1", port: launchOptions.port,
                                     username: "bcmac", password: Launcher.randomSecret())
        do {
            let pid = try await Launcher.launch(launchOptions, credentials: creds)
            launchedPID = pid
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
                launchedPID = Launcher.isAlive(pid) ? pid : nil
                if launchedPID != nil { _ = try? await c.run("exit", timeout: 3) }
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
        if launchedPID != nil, let c = client {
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
                    if let pid, !Launcher.isAlive(pid) {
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
            if launchedPID != nil { processLog = Launcher.logTail() }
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
