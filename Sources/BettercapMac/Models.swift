import Foundation

// MARK: - Generic JSON

enum JSONValue: Codable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else { self = .null }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .object(let o): try c.encode(o)
        case .array(let a): try c.encode(a)
        case .null: try c.encodeNil()
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    var isEmpty: Bool {
        switch self {
        case .null: return true
        case .object(let o): return o.isEmpty
        case .array(let a): return a.isEmpty
        case .string(let s): return s.isEmpty
        default: return false
        }
    }

    /// Short, single line rendering.
    var compact: String {
        switch self {
        case .string, .number, .bool: return string ?? ""
        case .null: return ""
        default:
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return (try? String(data: enc.encode(self), encoding: .utf8)) ?? ""
        }
    }

    var pretty: String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? String(data: enc.encode(self), encoding: .utf8)) ?? ""
    }
}

// MARK: - Date helpers

enum GoDate {
    nonisolated(unsafe) private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Parses Go RFC3339Nano timestamps. Returns nil for Go's zero time.
    static func parse(_ value: String?) -> Date? {
        guard var s = value, !s.isEmpty else { return nil }
        if let r = s.range(of: #"\.\d+"#, options: .regularExpression) {
            let digits = String(s[r].dropFirst())
            let ms = String((digits + "000").prefix(3))
            s.replaceSubrange(r, with: "." + ms)
        }
        let d = withFraction.date(from: s) ?? plain.date(from: s)
        if let d, d.timeIntervalSince1970 < 0 { return nil }
        return d
    }
}

enum Fmt {
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static func clock(_ d: Date?) -> String { d.map { time.string(from: $0) } ?? "" }

    static func ago(_ d: Date?) -> String {
        guard let d else { return "" }
        let s = Int(Date().timeIntervalSince(d))
        if s < 5 { return "ora" }
        if s < 60 { return "\(s)s fa" }
        if s < 3600 { return "\(s / 60)m fa" }
        if s < 86400 { return "\(s / 3600)h fa" }
        return "\(s / 86400)g fa"
    }

    static func uptime(_ d: Date?) -> String {
        guard let d else { return "-" }
        let s = max(0, Int(Date().timeIntervalSince(d)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%dh %02dm %02ds", h, m, sec) : String(format: "%dm %02ds", m, sec)
    }

    static func bytes(_ n: Int?) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n ?? 0), countStyle: .binary)
    }

    static func number(_ n: Int?) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: n ?? 0), number: .decimal)
    }

    static let ansi = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;]*[a-zA-Z]")

    static func stripANSI(_ s: String) -> String {
        ansi.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
    }
}

// MARK: - Session

struct BCSession: Decodable {
    var version: String?
    var os: String?
    var arch: String?
    var goversion: String?
    var resources: Resources?
    var interfaces: [NetInterface]?
    var interface: Endpoint?
    var gateway: Endpoint?
    var env: EnvData?
    var lan: LAN?
    var wifi: WiFiInfo?
    var ble: BLEInfo?
    var packets: PacketQueue?
    var startedAt: String?
    var active: Bool?
    var modules: [Module]?
    var caplets: [Caplet]?

    enum CodingKeys: String, CodingKey {
        case version, os, arch, goversion, resources, interfaces, interface, gateway, env, lan, wifi, ble, packets, active, modules, caplets
        case startedAt = "started_at"
    }

    func module(_ name: String) -> Module? { modules?.first { $0.name == name } }
    func isRunning(_ name: String) -> Bool { module(name)?.running ?? false }
    func envValue(_ key: String) -> String? { env?.data?[key] }
}

struct Caplet: Decodable, Identifiable, Hashable {
    var name: String
    var path: String?
    var size: Int?
    var code: [String]?
    var id: String { path ?? name }
    var sizeValue: Int { size ?? 0 }
    var folder: String { name.contains("/") ? String(name.split(separator: "/").first!) : "" }
}

struct Resources: Decodable {
    var cpus: Int?
    var maxCpus: Int?
    var goroutines: Int?
    var alloc: Int?
    var sys: Int?
    var gcs: Int?
    enum CodingKeys: String, CodingKey {
        case cpus, goroutines, alloc, sys, gcs
        case maxCpus = "max_cpus"
    }
}

struct NetInterface: Decodable, Identifiable {
    struct Address: Decodable { var address: String?; var type: String? }
    var index: Int?
    var mtu: Int?
    var name: String?
    var mac: String?
    var vendor: String?
    var flags: [String]?
    var addresses: [Address]?
    var id: String { name ?? "\(index ?? 0)" }
}

struct EnvData: Decodable { var data: [String: String]? }

struct Endpoint: Decodable, Identifiable, Hashable {
    var ipv4: String?
    var ipv6: String?
    var mac: String?
    var hostname: String?
    var alias: String?
    var vendor: String?
    var firstSeen: String?
    var lastSeen: String?
    var meta: JSONValue?

    enum CodingKeys: String, CodingKey {
        case ipv4, ipv6, mac, hostname, alias, vendor, meta
        case firstSeen = "first_seen"
        case lastSeen = "last_seen"
    }

    var id: String { mac ?? ipv4 ?? "?" }
    var ip: String { ipv4 ?? "" }
    var macAddress: String { mac ?? "" }
    var name: String { hostname ?? "" }
    var vendorName: String { vendor ?? "" }
    var aliasName: String { alias ?? "" }
    var lastSeenDate: Date { GoDate.parse(lastSeen) ?? .distantPast }
    var firstSeenDate: Date { GoDate.parse(firstSeen) ?? .distantPast }
    var ipSortKey: UInt32 {
        let parts = ip.split(separator: ".").compactMap { UInt32($0) }
        guard parts.count == 4 else { return .max }
        return parts.reduce(0) { $0 << 8 | $1 }
    }
    var displayName: String {
        if let a = alias, !a.isEmpty { return a }
        if let h = hostname, !h.isEmpty { return h }
        return ip
    }
}

struct LAN: Decodable { var hosts: [Endpoint]? }

struct WiFiStation: Decodable, Identifiable, Hashable {
    var ipv4: String?
    var mac: String?
    var hostname: String?
    var alias: String?
    var vendor: String?
    var firstSeen: String?
    var lastSeen: String?
    var frequency: Int?
    var channel: Int?
    var rssi: Int?
    var sent: Int?
    var received: Int?
    var encryption: String?
    var cipher: String?
    var authentication: String?
    var wps: [String: String]?
    var clients: [WiFiStation]?
    var handshake: Bool?

    enum CodingKeys: String, CodingKey {
        case ipv4, mac, hostname, alias, vendor, frequency, channel, rssi, sent, received
        case encryption, cipher, authentication, wps, clients, handshake
        case firstSeen = "first_seen"
        case lastSeen = "last_seen"
    }

    var id: String { mac ?? UUID().uuidString }
    var essid: String { (hostname?.isEmpty == false ? hostname! : "<nascosta>") }
    var bssid: String { mac ?? "" }
    var rssiValue: Int { rssi ?? -100 }
    var channelValue: Int { channel ?? 0 }
    var enc: String { encryption ?? "" }
    var clientCount: Int { clients?.count ?? 0 }
    var vendorName: String { vendor ?? "" }
    var hasHandshake: Bool { handshake ?? false }
    var lastSeenDate: Date { GoDate.parse(lastSeen) ?? .distantPast }
    var isOpen: Bool { enc.isEmpty || enc.uppercased() == "OPEN" }
}

struct WiFiInfo: Decodable { var aps: [WiFiStation]? }

struct BLEDevice: Decodable, Identifiable, Hashable {
    var lastSeen: String?
    var name: String?
    var mac: String?
    var alias: String?
    var vendor: String?
    var rssi: Int?
    var connectable: Bool?
    var flags: String?

    enum CodingKeys: String, CodingKey {
        case name, mac, alias, vendor, rssi, connectable, flags
        case lastSeen = "last_seen"
    }

    var id: String { mac ?? UUID().uuidString }
    var deviceName: String { name ?? "" }
    var macAddress: String { mac ?? "" }
    var vendorName: String { vendor ?? "" }
    var rssiValue: Int { rssi ?? -100 }
    var lastSeenDate: Date { GoDate.parse(lastSeen) ?? .distantPast }
}

struct BLEInfo: Decodable { var devices: [BLEDevice]? }

struct PacketQueue: Decodable {
    struct Stats: Decodable {
        var sent: Int?
        var received: Int?
        var pktsReceived: Int?
        var errors: Int?
        enum CodingKeys: String, CodingKey {
            case sent, received, errors
            case pktsReceived = "pkts_received"
        }
    }
    struct Traffic: Decodable { var sent: Int?; var received: Int? }
    var stats: Stats?
    var protos: [String: Int]?
    var traffic: [String: Traffic]?
}

struct Module: Decodable, Identifiable, Hashable {
    static func == (a: Module, b: Module) -> Bool { a.name == b.name && a.running == b.running }
    func hash(into h: inout Hasher) { h.combine(name) }

    var name: String
    var description: String?
    var author: String?
    var parameters: [String: ModuleParam]?
    var handlers: [Handler]?
    var running: Bool?
    var state: [String: JSONValue]?

    var id: String { name }
    var isRunning: Bool { running ?? false }
    var sortedParams: [ModuleParam] { (parameters?.values.map { $0 } ?? []).sorted { $0.name < $1.name } }
}

struct ModuleParam: Decodable, Identifiable, Hashable {
    var name: String
    var type: Int?
    var description: String?
    var defaultValue: String?
    var currentValue: String?
    var validator: String?

    enum CodingKeys: String, CodingKey {
        case name, type, description, validator
        case defaultValue = "default_value"
        case currentValue = "current_value"
    }

    var id: String { name }
    var isBool: Bool { type == 1 }
}

struct Handler: Decodable, Hashable, Identifiable {
    var name: String
    var description: String?
    var parser: String?
    var id: String { name }
}

// MARK: - Events

struct BCEvent: Decodable, Identifiable {
    let id = UUID()
    var tag: String
    var time: String?
    var data: JSONValue?

    enum CodingKeys: String, CodingKey { case tag, time, data }

    var date: Date? { GoDate.parse(time) }
    var dedupKey: String { "\(time ?? "")|\(tag)" }
    var isSniff: Bool { tag.hasPrefix("net.sniff.") }

    var category: String {
        let parts = tag.split(separator: ".")
        return parts.first.map(String.init) ?? tag
    }

    var summary: String {
        guard let data else { return "" }
        switch tag {
        case "sys.log":
            return Fmt.stripANSI(data["Message"]?.string ?? data["message"]?.string ?? data.compact)
        case _ where tag.hasPrefix("endpoint."):
            return [data["ipv4"]?.string, data["mac"]?.string, data["hostname"]?.string, data["vendor"]?.string]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        case _ where tag.hasPrefix("wifi."):
            if let ap = data["AP"] ?? data["ap"], let client = data["Client"] ?? data["client"] {
                return "\(client["mac"]?.string ?? "") ↔ \(ap["hostname"]?.string ?? ap["mac"]?.string ?? "")"
            }
            return [data["hostname"]?.string, data["mac"]?.string, data["encryption"]?.string, data["vendor"]?.string]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        case _ where tag.hasPrefix("ble."):
            return [data["name"]?.string, data["mac"]?.string, data["vendor"]?.string]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        case _ where tag.hasPrefix("net.sniff."):
            return Fmt.stripANSI(data["message"]?.string ?? data.compact)
        default:
            return Fmt.stripANSI(data.compact)
        }
    }

    var logLevel: Int? {
        guard tag == "sys.log" else { return nil }
        if case .number(let n)? = data?["Level"] ?? data?["level"] { return Int(n) }
        return nil
    }
}

struct SniffRecord: Identifiable {
    let id: UUID
    let date: Date?
    let protocolName: String
    let from: String
    let to: String
    let message: String
    let tag: String
    let payload: JSONValue?

    init(_ e: BCEvent) {
        id = e.id
        tag = e.tag
        let d = e.data
        date = GoDate.parse(d?["time"]?.string) ?? e.date
        protocolName = (d?["protocol"]?.string ?? String(e.tag.dropFirst("net.sniff.".count))).uppercased()
        from = d?["from"]?.string ?? ""
        to = d?["to"]?.string ?? ""
        message = Fmt.stripANSI(d?["message"]?.string ?? "")
        payload = d?["data"]
    }
}

struct ConsoleEntry: Identifiable {
    let id = UUID()
    let command: String
    var output: String
    var isError: Bool
    let date = Date()
}
