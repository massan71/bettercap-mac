import Foundation
import Observation
import Sparkle

/// App self-updates through Sparkle (appcast in the GitHub repository).
@MainActor
@Observable
final class AppUpdater {
    static let shared = AppUpdater()

    @ObservationIgnored private var controller: SPUStandardUpdaterController?

    var available: Bool { controller != nil }

    var automaticChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    init() {
        // Sparkle needs a real .app bundle with SUFeedURL (not `swift run`).
        if Bundle.main.bundleURL.pathExtension == "app",
           Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil {
            controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        }
    }

    func checkForUpdates() { controller?.checkForUpdates(nil) }
}

/// Updates bettercap itself through Homebrew.
@MainActor
@Observable
final class BettercapUpdater {
    static let shared = BettercapUpdater()

    var installedVersion: String?
    var latestVersion: String?
    var isBrewManaged = false
    var busy = false
    var output = ""
    var message: String?

    static var brewPath: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var brewBettercap: String? {
        ["/opt/homebrew/bin/bettercap", "/usr/local/bin/bettercap"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var updateAvailable: Bool {
        guard let i = installedVersion, let l = latestVersion else { return false }
        return i.compare(l, options: .numeric) == .orderedAscending
    }

    func refresh(binaryPath: String) async {
        let resolved = URL(fileURLWithPath: binaryPath).resolvingSymlinksInPath().path
        isBrewManaged = resolved.contains("/Cellar/bettercap/")
        installedVersion = await Self.version(of: binaryPath)
        latestVersion = nil
        guard Self.brewPath != nil else { return }
        busy = true
        defer { busy = false }
        let json = await Self.run(Self.brewPath!, ["info", "--json=v2", "bettercap"], stream: nil)
        if let data = json.output.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let f = (obj["formulae"] as? [[String: Any]])?.first,
           let v = (f["versions"] as? [String: Any])?["stable"] as? String {
            latestVersion = v
        }
    }

    /// `brew upgrade bettercap` (or `brew install` if it isn't installed with brew yet).
    func upgrade() async -> Bool {
        guard let brew = Self.brewPath else {
            message = "Homebrew non è installato: scaricalo da brew.sh."
            return false
        }
        busy = true
        output = ""
        message = nil
        defer { busy = false }
        let args = Self.brewBettercap == nil ? ["install", "bettercap"] : ["upgrade", "bettercap"]
        output = "$ brew \(args.joined(separator: " "))\n"
        let r = await Self.run(brew, args, stream: { [weak self] chunk in
            Task { @MainActor in self?.output += chunk }
        })
        if r.status == 0 {
            message = "bettercap aggiornato."
            return true
        }
        message = "brew è terminato con codice \(r.status)."
        return false
    }

    static func version(of path: String) async -> String? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let r = await run(path, ["-version"], stream: nil)
        // "bettercap v2.42.0 (built for ...)"
        return r.output.split(separator: " ").dropFirst().first
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "v\n")) }
    }

    nonisolated static func run(_ path: String, _ args: [String],
                                stream: (@Sendable (String) -> Void)?) async -> (status: Int32, output: String) {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["HOMEBREW_NO_ENV_HINTS"] = "1"
            env["HOMEBREW_NO_COLOR"] = "1"
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            p.environment = env
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            let collected = OutputBox()
            pipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                guard !d.isEmpty else { return }
                let s = String(decoding: d, as: UTF8.self)
                collected.append(s)
                stream?(s)
            }
            p.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                collected.append(rest)
                if !rest.isEmpty { stream?(rest) }
                cont.resume(returning: (proc.terminationStatus, collected.value))
            }
            do { try p.run() } catch { cont.resume(returning: (-1, error.localizedDescription)) }
        }
    }
}

private final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var s = ""
    func append(_ x: String) { lock.lock(); s += x; lock.unlock() }
    var value: String { lock.lock(); defer { lock.unlock() }; return s }
}
