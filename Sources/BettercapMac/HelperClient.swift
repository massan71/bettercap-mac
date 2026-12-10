import Foundation
import CryptoKit
import HelperShared

enum HelperError: LocalizedError {
    case unreachable
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unreachable: return "L'helper privilegiato non risponde."
        case .failed(let m): return m
        }
    }
}

/// Talks to the privileged helper over its Unix socket, and installs or removes it.
enum HelperClient {
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: HelperConstants.plistPath) }

    static func send(_ req: HelperRequest) async throws -> HelperResponse {
        try await Task.detached(priority: .userInitiated) {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw HelperError.unreachable }
            defer { close(fd) }
            var addr = UnixSocket.address(HelperConstants.socketPath)
            let ok = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard ok == 0 else { throw HelperError.unreachable }
            var tv = timeval(tv_sec: 20, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            UnixSocket.writeAll(fd, try JSONEncoder().encode(req))
            let data = UnixSocket.readLine(fd)
            guard let resp = try? JSONDecoder().decode(HelperResponse.self, from: data) else {
                throw HelperError.unreachable
            }
            if !resp.ok { throw HelperError.failed(resp.error ?? "Errore dell'helper") }
            return resp
        }.value
    }

    static func status() async -> HelperResponse? { try? await send(HelperRequest(op: .status)) }

    /// The helper binary bundled with this copy of the app.
    static var bundledHelperURL: URL? {
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/BettercapHelper"),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("BettercapHelper"),
        ].compactMap { $0 }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Installs (or reinstalls) the helper and a root-owned copy of bettercap. One admin prompt.
    static func install(bettercapPath: String) async throws {
        guard let helper = bundledHelperURL else { throw HelperError.failed("Helper non trovato nel pacchetto dell'app.") }
        guard FileManager.default.isExecutableFile(atPath: bettercapPath) else {
            throw LaunchError.binaryMissing(bettercapPath)
        }
        // Resolve symlinks (Homebrew's bin/bettercap points into the Cellar).
        let realBettercap = URL(fileURLWithPath: bettercapPath).resolvingSymlinksInPath().path

        let plist: [String: Any] = [
            "Label": HelperConstants.label,
            "ProgramArguments": [HelperConstants.helperPath, "--uid", String(getuid())],
            "RunAtLoad": true,
            "KeepAlive": true,
            "StandardOutPath": "/var/log/net.sangalli.BettercapMac.helper.log",
            "StandardErrorPath": "/var/log/net.sangalli.BettercapMac.helper.log",
        ]
        let tmpPlist = Launcher.supportDir.appendingPathComponent("helper.plist")
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: tmpPlist)

        // Root processes started through osascript can't read ~/Downloads, ~/Desktop or
        // ~/Documents (macOS privacy protection, "Operation not permitted"), so the app
        // copies both binaries to its own folder first, as the user.
        let staging = Launcher.supportDir.appendingPathComponent("staging", isDirectory: true)
        let fm = FileManager.default
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let stagedHelper = staging.appendingPathComponent("BettercapHelper")
        let stagedBettercap = staging.appendingPathComponent("bettercap")
        // The staging folder is writable by this user, so another program running as this user
        // could swap a file while the password prompt is open. The app hashes exactly the bytes
        // it stages, and the root script checks the installed (root-owned) copies against those
        // hashes before loading anything.
        let helperHash: String, bettercapHash: String
        do {
            let helperData = try Data(contentsOf: helper)
            let bettercapData = try Data(contentsOf: URL(fileURLWithPath: realBettercap))
            helperHash = sha256(helperData)
            bettercapHash = sha256(bettercapData)
            try helperData.write(to: stagedHelper)
            try bettercapData.write(to: stagedBettercap)
        } catch {
            throw HelperError.failed("Impossibile copiare i file da installare: \(error.localizedDescription)\nSe macOS ha chiesto l'accesso alla cartella, consentilo e riprova.")
        }
        defer { try? fm.removeItem(at: staging) }

        let q = Launcher.shellQuote
        let support = HelperConstants.supportDir
        let script = [
            "set -e",
            "/bin/launchctl bootout system/\(HelperConstants.label) 2>/dev/null || true",
            "/bin/mkdir -p /Library/PrivilegedHelperTools \(q(support))",
            "/usr/bin/install -o root -g wheel -m 755 \(q(stagedHelper.path)) \(q(HelperConstants.helperPath))",
            "/usr/bin/install -o root -g wheel -m 755 \(q(stagedBettercap.path)) \(q(HelperConstants.bettercapPath))",
            "/usr/sbin/chown root:wheel \(q(support)); /bin/chmod 755 \(q(support))",
            "/usr/bin/install -o root -g wheel -m 644 \(q(tmpPlist.path)) \(q(HelperConstants.plistPath))",
            verify(HelperConstants.helperPath, helperHash),
            verify(HelperConstants.bettercapPath, bettercapHash),
            verify(HelperConstants.plistPath, sha256(plistData)),
            "/bin/launchctl bootstrap system \(q(HelperConstants.plistPath))",
        ].joined(separator: "; ")
        try await Launcher.runAsAdmin(script, prompt: "Bettercap installa un helper per avviare bettercap senza chiedere ogni volta la password.")
        try? FileManager.default.removeItem(at: tmpPlist)

        // Wait for the daemon to open its socket.
        for _ in 0..<30 {
            if await status() != nil { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
        throw HelperError.failed("Helper installato ma non raggiungibile. Controlla Impostazioni di Sistema › Generali › Elementi login ed estensioni: \"Bettercap\" deve essere consentito in background.")
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Shell step: if an installed file's hash differs from the expected one, remove everything
    /// that was installed and stop before launchd loads it.
    private static func verify(_ path: String, _ hash: String) -> String {
        let q = Launcher.shellQuote
        let cleanup = "/bin/rm -f \(q(HelperConstants.plistPath)) \(q(HelperConstants.helperPath)) \(q(HelperConstants.bettercapPath))"
        return "[ \"$(/usr/bin/shasum -a 256 \(q(path)) | /usr/bin/cut -d ' ' -f 1)\" = \(q(hash)) ] || { \(cleanup); echo 'File modificato durante l installazione: \(path)' >&2; exit 1; }"
    }

    static func uninstall() async throws {
        let q = Launcher.shellQuote
        let script = [
            "/bin/launchctl bootout system/\(HelperConstants.label) 2>/dev/null || true",
            "/bin/rm -f \(q(HelperConstants.plistPath)) \(q(HelperConstants.helperPath)) \(q(HelperConstants.socketPath))",
            "/bin/rm -rf \(q(HelperConstants.supportDir))",
        ].joined(separator: "; ")
        try await Launcher.runAsAdmin(script, prompt: "Bettercap rimuove l'helper privilegiato.")
    }

    static var bettercapLogTail: String {
        guard let h = FileHandle(forReadingAtPath: HelperConstants.logPath) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let start = size > 64_000 ? size - 64_000 : 0
        try? h.seek(toOffset: start)
        return Fmt.stripANSI(String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self))
    }
}
