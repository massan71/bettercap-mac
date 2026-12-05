import Foundation
import Security

struct LaunchOptions: Codable, Equatable {
    var binaryPath: String = Launcher.defaultBinaryPath()
    var interface: String = ""
    var port: Int = 8081
    var startupCommands: String = "net.recon on"
}

enum LaunchError: LocalizedError {
    case binaryMissing(String)
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .binaryMissing(let p): return "Binario bettercap non trovato: \(p)"
        case .cancelled: return "Autorizzazione annullata."
        case .failed(let m): return m
        }
    }
}

/// Starts bettercap as root through the standard macOS administrator prompt.
enum Launcher {
    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("BettercapMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var logURL: URL { supportDir.appendingPathComponent("bettercap.log") }
    static var capletURL: URL { supportDir.appendingPathComponent("bettercapmac-session.cap") }
    static var fifoURL: URL { supportDir.appendingPathComponent("stdin.fifo") }

    static func defaultBinaryPath() -> String {
        var candidates: [String] = []
        // .../bettercap-2.42.0/BettercapMac/build/Bettercap.app -> ../../bettercap
        let app = Bundle.main.bundleURL
        candidates.append(app.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("bettercap").path)
        // Source location (useful with `swift run`).
        let src = URL(fileURLWithPath: #filePath)
        candidates.append(src.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("bettercap").path)
        candidates += ["/opt/homebrew/bin/bettercap", "/usr/local/bin/bettercap"]
        let fm = FileManager.default
        return candidates.first { fm.isExecutableFile(atPath: $0) } ?? candidates[0]
    }

    static func randomSecret(_ length: Int = 32) -> String {
        let chars = Array("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        return String(bytes.map { chars[Int($0) % chars.count] })
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Returns the pid of the root bettercap process.
    static func launch(_ opts: LaunchOptions, credentials: ConnectionConfig) async throws -> Int32 {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: opts.binaryPath) else { throw LaunchError.binaryMissing(opts.binaryPath) }

        // Session caplet: API credentials live here (mode 600) rather than on the command line.
        var lines = [
            "set api.rest.address \(credentials.host)",
            "set api.rest.port \(credentials.port)",
            "set api.rest.username \(credentials.username)",
            "set api.rest.password \(credentials.password)",
            "set api.rest.websocket true",
            "api.rest on",
        ]
        lines += opts.startupCommands
            .split(whereSeparator: { $0 == "\n" || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        try? fm.removeItem(at: capletURL)
        try (lines.joined(separator: "\n") + "\n").write(to: capletURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: capletURL.path)

        // bettercap's prompt busy-loops on EOF, so give it a stdin that never ends.
        try? fm.removeItem(at: fifoURL)
        guard mkfifo(fifoURL.path, 0o600) == 0 else {
            throw LaunchError.failed("Impossibile creare la FIFO in \(fifoURL.path)")
        }

        let binDir = URL(fileURLWithPath: opts.binaryPath).deletingLastPathComponent().path
        // Stop instances left over by a previous run of the app. The pattern is
        // anchored to the start of the command line, so it matches bettercap itself
        // but not this shell or osascript, whose arguments contain the same text.
        var cmd = "/usr/bin/pkill -f '^[^ ]*/bettercap -no-colors -no-history -caplet' && sleep 1; "
        cmd += "cd \(shellQuote(binDir)); /bin/rm -f \(shellQuote(logURL.path)); "
        cmd += "trap '' HUP; \(shellQuote(opts.binaryPath)) -no-colors -no-history -caplet \(shellQuote(capletURL.path))"
        let iface = opts.interface.trimmingCharacters(in: .whitespaces)
        if !iface.isEmpty { cmd += " -iface \(shellQuote(iface))" }
        cmd += " 0<> \(shellQuote(fifoURL.path)) > \(shellQuote(logURL.path)) 2>&1 & echo $!"

        let script = "do shell script \(appleScriptString(cmd)) with prompt \(appleScriptString("Bettercap ha bisogno dei privilegi di amministratore per catturare il traffico di rete.")) with administrator privileges"
        let out = try await osascript(script)
        guard let pid = Int32(out.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw LaunchError.failed("Avvio non riuscito: \(out)")
        }
        return pid
    }

    /// Runs a shell command as root through the macOS administrator prompt.
    @discardableResult
    static func runAsAdmin(_ cmd: String, prompt: String) async throws -> String {
        let script = "do shell script \(appleScriptString(cmd)) with prompt \(appleScriptString(prompt)) with administrator privileges"
        return try await osascript(script)
    }

    /// Kills a root process (asks for the admin password again).
    static func forceKill(pid: Int32) async throws {
        let script = "do shell script \(appleScriptString("kill \(pid) 2>/dev/null; sleep 1; kill -9 \(pid) 2>/dev/null; true")) with administrator privileges"
        _ = try await osascript(script)
    }

    static func isAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    static func logTail(maxBytes: Int = 64_000) -> String {
        guard let h = try? FileHandle(forReadingFrom: logURL) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? h.seek(toOffset: start)
        let data = (try? h.readToEnd()) ?? Data()
        return Fmt.stripANSI(String(decoding: data, as: UTF8.self))
    }

    private static func osascript(_ script: String) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            p.terminationHandler = { proc in
                let o = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                let e = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                if proc.terminationStatus == 0 {
                    cont.resume(returning: o)
                } else if e.contains("-128") {
                    cont.resume(throwing: LaunchError.cancelled)
                } else {
                    let msg = e.trimmingCharacters(in: .whitespacesAndNewlines)
                    cont.resume(throwing: LaunchError.failed(msg.isEmpty
                        ? "Avvio non riuscito: osascript è terminato con codice \(proc.terminationStatus)." : msg))
                }
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }
}

/// Minimal Keychain storage for the "connect" password.
enum Keychain {
    private static let service = "net.sangalli.BettercapMac"

    static func save(_ password: String, account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData as String] = Data(password.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load(account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}
