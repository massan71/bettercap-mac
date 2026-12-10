import Foundation

/// Which startup commands the privileged helper accepts.
///
/// The helper runs bettercap as root without asking for a password, so anything it forwards
/// to bettercap runs as root too. bettercap can run shell commands (`! cmd`), load caplets from
/// any path (`include`, or any line that is not a known command), write files anywhere
/// (`*.output`, `*.file`), load scripts (`*.proxy.script`) and re-expose its REST API
/// (`set api.rest.address`). Forwarding the client's commands as they are would let any program
/// running as this user become root, so the helper only accepts lines that exactly match the
/// common, harmless startup commands below. Everything else can still be run after launch from
/// the app's console, or by starting bettercap with the administrator password.
public enum CommandPolicy {
    public static let maxCommands = 64
    public static let maxLineLength = 512

    /// Modules whose `on` / `off` handlers may be used at startup.
    static let toggleModules: Set<String> = [
        "net.recon", "net.probe", "net.sniff", "arp.spoof", "arp.ban", "ndp.spoof", "ndp.ban",
        "dns.spoof", "dhcp6.spoof", "wifi.recon", "ble.recon", "hid.recon", "gps", "events.stream",
        "zerogod.discovery", "mac.changer", "can.recon",
    ]

    /// Commands without arguments.
    static let plainCommands: Set<String> = [
        "active", "clear", "net.show", "net.clear", "wifi.show", "wifi.clear", "ble.show", "ble.clear",
        "hid.show", "hid.clear", "events.clear", "events.show", "syn.scan.progress", "gps.show",
        "can.show", "can.clear",
    ]

    static let mac = "(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}"

    /// Commands with arguments, anchored at both ends. Each one is a stricter version of the
    /// pattern bettercap itself uses, so a line that passes is always handled by that command
    /// and can never fall through to bettercap's "load a caplet with this name" fallback.
    static let patterns: [String] = [
        #"^sleep \d{1,5}$"#,
        #"^get [A-Za-z0-9_.$*\-]+$"#,
        #"^wifi\.recon "# + mac + "$",
        #"^wifi\.recon\.channel ([0-9]+(?:[, ]+[0-9]+)*|clear)$"#,
        #"^wifi\.(deauth|assoc) ("# + mac + #"|all|\*)$"#,
        #"^ble\.enum "# + mac + "$",
        #"^hid\.sniff ([A-Fa-f0-9]{2}(?::[A-Fa-f0-9]{2}){4}|clear)$"#,
        #"^syn\.scan (stop|off)$"#,
        #"^syn\.scan [0-9A-Fa-f.:/,\-]+( \d{1,5}){0,2}$"#,
        #"^events\.show \d{1,6}$"#,
        #"^events\.(ignore|include) [A-Za-z0-9_.*\-]+$"#,
    ]

    /// `set` is allowed except for parameters that touch files, scripts, certificates,
    /// listening addresses of servers and proxies, or that run other commands.
    static let deniedKeyPrefixes: [String] = [
        "api.", "caplets.", "ticker.", "update.", "ui.", "c2.", "mcp.", "graph.",
        "http.", "https.", "any.proxy.", "packet.proxy.", "tcp.", "dns.proxy.", "ssh.", "mysql.",
        "zerogod.advertise", "zerogod.impersonate", "zerogod.ipp", "can.dbc",
    ]
    static let deniedKeySegments: Set<String> = [
        "output", "file", "path", "save_path", "script", "certificate", "key", "hostkey",
        "infile", "outfile", "commands", "dir", "ca",
    ]

    /// Same normalisation bettercap applies before parsing: trims the line and collapses the
    /// spaces after the first word. The helper forwards the normalised form it validated.
    public static func normalize(_ raw: String) -> String {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard let sp = line.firstIndex(of: " ") else { return line }
        let rest = line[sp...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? String(line[..<sp]) : String(line[..<sp]) + " " + rest
    }

    /// Returns nil when the command is allowed, otherwise the reason it is not.
    public static func rejectionReason(_ raw: String) -> String? {
        let line = normalize(raw)
        if line.isEmpty { return "comando vuoto" }
        if line.count > maxLineLength { return "comando troppo lungo" }
        if line.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return "caratteri di controllo non ammessi"
        }
        if line.contains(";") { return "un comando per riga, senza ';'" }

        let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        let verb = String(parts[0])

        if parts.count == 1 {
            return plainCommands.contains(verb) ? nil : "comando non consentito all'avvio tramite l'helper"
        }
        let rest = String(parts[1])

        if toggleModules.contains(verb), rest == "on" || rest == "off" { return nil }

        if verb == "set" {
            let kv = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard kv.count == 2 else { return "sintassi: set PARAMETRO VALORE" }
            return keyRejectionReason(String(kv[0]))
        }

        for p in patterns where line.range(of: p, options: .regularExpression) != nil {
            return nil
        }
        return "comando non consentito all'avvio tramite l'helper"
    }

    static func keyRejectionReason(_ key: String) -> String? {
        let k = key.lowercased()
        guard k.range(of: #"^[a-z0-9][a-z0-9_.\-]*$"#, options: .regularExpression) != nil else {
            return "nome di parametro non valido"
        }
        if deniedKeyPrefixes.contains(where: { k.hasPrefix($0) }) {
            return "parametro non consentito all'avvio tramite l'helper"
        }
        if k.split(separator: ".").contains(where: { deniedKeySegments.contains(String($0)) }) {
            return "i parametri che leggono o scrivono file non sono consentiti tramite l'helper"
        }
        return nil
    }

    /// Returns the first rejected command and why, or nil when all of them are allowed.
    public static func firstRejected(_ commands: [String]) -> (command: String, reason: String)? {
        if commands.count > maxCommands { return ("", "troppi comandi (massimo \(maxCommands))") }
        for c in commands {
            if let r = rejectionReason(c) { return (c, r) }
        }
        return nil
    }
}
