import Foundation
import Security
import HelperShared

// Privileged helper for Bettercap per macOS.
//
// Runs as root from /Library/LaunchDaemons. It listens on a Unix socket that only
// the user who installed it can open (file mode 600 + peer uid check), and it can
// do exactly three things: report status, start the protected copy of bettercap in
// /Library/Application Support/BettercapMac, and stop it.

setvbuf(stdout, nil, _IOLBF, 0)

func log(_ s: String) { print("[helper] \(s)") }

guard let uidIndex = CommandLine.arguments.firstIndex(of: "--uid"),
      uidIndex + 1 < CommandLine.arguments.count,
      let allowedUID = uid_t(CommandLine.arguments[uidIndex + 1]) else {
    log("missing --uid")
    exit(64)
}

final class BettercapRunner {
    let allowedUID: uid_t
    init(uid: uid_t) { allowedUID = uid }

    var process: Process?
    var stdinPipe: Pipe?
    var port = 8081
    var username = ""
    var password = ""

    var running: Bool { process?.isRunning ?? false }

    func status() -> HelperResponse {
        guard running, let p = process else { return HelperResponse(ok: true, bettercapVersion: bettercapVersion()) }
        return HelperResponse(ok: true, running: true, pid: p.processIdentifier, port: port,
                              username: username, password: password, bettercapVersion: bettercapVersion())
    }

    func bettercapVersion() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: HelperConstants.bettercapPath)
        p.arguments = ["-version"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return s.split(separator: " ").dropFirst().first.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "v\n")) }
    }

    func start(_ req: HelperRequest) -> HelperResponse {
        if running { _ = stop() }

        let port = req.port ?? 8081
        guard (1024...65535).contains(port) else { return HelperResponse(ok: false, error: "Porta non valida") }
        let iface = (req.interface ?? "").trimmingCharacters(in: .whitespaces)
        guard iface.isEmpty || iface.range(of: "^[A-Za-z0-9]{1,15}$", options: .regularExpression) != nil else {
            return HelperResponse(ok: false, error: "Nome interfaccia non valido")
        }
        // Only allowlisted startup commands: everything forwarded here runs as root.
        let commands = (req.commands ?? []).map(CommandPolicy.normalize).filter { !$0.isEmpty }
        if let bad = CommandPolicy.firstRejected(commands) {
            log("rejected startup command: \(bad.reason)")
            return HelperResponse(ok: false, error: bad.command.isEmpty
                ? "Comandi di avvio non validi: \(bad.reason)."
                : "Comando di avvio non consentito tramite l'helper: \"\(bad.command)\" (\(bad.reason)). Eseguilo dalla Console dopo l'avvio, oppure avvia bettercap con la password di amministratore.")
        }
        guard FileManager.default.isExecutableFile(atPath: HelperConstants.bettercapPath) else {
            return HelperResponse(ok: false, error: "bettercap non trovato in \(HelperConstants.bettercapPath): reinstalla l'helper dall'app")
        }

        let user = "bcmac"
        let pass = randomSecret()
        let caplet = HelperConstants.supportDir + "/session.cap"
        var lines = [
            "set api.rest.address 127.0.0.1",
            "set api.rest.port \(port)",
            "set api.rest.username \(user)",
            "set api.rest.password \(pass)",
            "set api.rest.websocket true",
            "api.rest on",
        ]
        lines += commands
        let fm = FileManager.default
        fm.createFile(atPath: caplet, contents: Data((lines.joined(separator: "\n") + "\n").utf8),
                      attributes: [.posixPermissions: 0o600])

        // Log readable only by the allowed user: it can contain sniffed data.
        let logPath = HelperConstants.logPath
        try? fm.removeItem(atPath: logPath)
        fm.createFile(atPath: logPath, contents: nil, attributes: [.posixPermissions: 0o600])
        chown(logPath, allowedUID, gid_t(20))
        guard let logHandle = FileHandle(forWritingAtPath: logPath) else {
            return HelperResponse(ok: false, error: "Impossibile scrivere il log")
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: HelperConstants.bettercapPath)
        var args = ["-no-colors", "-no-history", "-caplet", caplet]
        if !iface.isEmpty { args += ["-iface", iface] }
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: HelperConstants.supportDir)
        // Fixed environment: no CAPSPATH or other variables that could add caplet folders.
        p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/var/root", "LANG": "en_US.UTF-8"]
        // bettercap's prompt busy-loops on EOF, so keep stdin open and silent.
        let input = Pipe()
        p.standardInput = input
        p.standardOutput = logHandle
        p.standardError = logHandle
        p.terminationHandler = { proc in
            log("bettercap exited with status \(proc.terminationStatus)")
        }
        do { try p.run() } catch {
            return HelperResponse(ok: false, error: "Avvio non riuscito: \(error.localizedDescription)")
        }
        process = p
        stdinPipe = input
        self.port = port
        username = user
        password = pass
        log("bettercap started, pid \(p.processIdentifier)")
        return status()
    }

    func stop() -> HelperResponse {
        guard let p = process, p.isRunning else {
            process = nil
            return HelperResponse(ok: true)
        }
        let pid = p.processIdentifier
        kill(pid, SIGINT)
        for _ in 0..<30 where p.isRunning { usleep(100_000) }
        if p.isRunning { p.terminate() }
        for _ in 0..<20 where p.isRunning { usleep(100_000) }
        if p.isRunning { kill(pid, SIGKILL) }
        try? stdinPipe?.fileHandleForWriting.close()
        process = nil
        stdinPipe = nil
        log("bettercap stopped")
        return HelperResponse(ok: true)
    }

    private func randomSecret() -> String {
        let chars = Array("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return String(bytes.map { chars[Int($0) % chars.count] })
    }
}

let runner = BettercapRunner(uid: allowedUID)
signal(SIGPIPE, SIG_IGN)
signal(SIGTERM) { _ in
    _ = runner.stop()
    unlink(HelperConstants.socketPath)
    exit(0)
}

// Socket setup
let path = HelperConstants.socketPath
unlink(path)
let server = socket(AF_UNIX, SOCK_STREAM, 0)
guard server >= 0 else { log("socket() failed"); exit(1) }
var addr = UnixSocket.address(path)
let bound = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
}
guard bound == 0 else { log("bind() failed: \(errno)"); exit(1) }
chown(path, allowedUID, gid_t(20))
chmod(path, 0o600)
guard listen(server, 8) == 0 else { log("listen() failed"); exit(1) }
log("listening on \(path) for uid \(allowedUID)")

let decoder = JSONDecoder()
let encoder = JSONEncoder()

while true {
    let fd = accept(server, nil, nil)
    if fd < 0 { continue }
    var euid: uid_t = 0, egid: gid_t = 0
    guard getpeereid(fd, &euid, &egid) == 0, euid == allowedUID || euid == 0 else {
        log("rejected connection from uid \(euid)")
        close(fd)
        continue
    }
    var tv = timeval(tv_sec: 10, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    let response: HelperResponse
    if let req = try? decoder.decode(HelperRequest.self, from: UnixSocket.readLine(fd)) {
        switch req.op {
        case .status: response = runner.status()
        case .start: response = runner.start(req)
        case .stop: response = runner.stop()
        }
    } else {
        response = HelperResponse(ok: false, error: "Richiesta non valida")
    }
    if let data = try? encoder.encode(response) { UnixSocket.writeAll(fd, data) }
    close(fd)
}
