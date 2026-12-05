import Foundation
import CoreWLAN
import Observation

/// Launch settings saved for one network, recognised by its gateway's MAC address.
struct NetworkProfile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var gatewayMAC: String
    var gatewayIP: String
    var ssid: String?
    var interface: String
    var port: Int
    var startupCommands: String
}

/// The network this Mac is on right now (no root or location permission needed).
struct CurrentNetwork: Equatable {
    var interface: String
    var gatewayIP: String
    var gatewayMAC: String
    var ssid: String?

    var label: String {
        if let ssid, !ssid.isEmpty { return ssid }
        return "Rete \(gatewayIP)"
    }

    static func detect() async -> CurrentNetwork? {
        await Task.detached {
            let route = run("/sbin/route", ["-n", "get", "default"])
            func field(_ name: String) -> String? {
                route.split(separator: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .first { $0.hasPrefix(name + ":") }
                    .map { String($0.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces) }
            }
            guard let gw = field("gateway"), let iface = field("interface") else { return nil }
            let arp = run("/usr/sbin/arp", ["-n", gw])
            // "? (10.0.1.1) at aa:bb:cc:dd:ee:ff on en0 ifscope [ethernet]"
            var mac = ""
            if let r = arp.range(of: #" at ([0-9a-fA-F:]+) "#, options: .regularExpression) {
                mac = String(arp[r]).replacingOccurrences(of: " at ", with: "").trimmingCharacters(in: .whitespaces)
            }
            // SSID is only available with Location permission; it's just a nicer label.
            let ssid = CWWiFiClient.shared().interface(withName: iface)?.ssid()
            return CurrentNetwork(interface: iface, gatewayIP: gw, gatewayMAC: normalize(mac), ssid: ssid)
        }.value
    }

    /// arp prints "a:b:c..." without leading zeros; bettercap uses "0a:0b:...".
    static func normalize(_ mac: String) -> String {
        mac.lowercased().split(separator: ":").map { $0.count == 1 ? "0" + $0 : String($0) }.joined(separator: ":")
    }

    private static func run(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

@MainActor
@Observable
final class ProfileStore {
    static let shared = ProfileStore()

    var profiles: [NetworkProfile] = [] { didSet { save() } }
    var current: CurrentNetwork?
    var autoApply: Bool = UserDefaults.standard.object(forKey: "profilesAutoApply") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoApply, forKey: "profilesAutoApply") }
    }

    init() {
        if let d = UserDefaults.standard.data(forKey: "networkProfiles"),
           let p = try? JSONDecoder().decode([NetworkProfile].self, from: d) {
            profiles = p
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(profiles) { UserDefaults.standard.set(d, forKey: "networkProfiles") }
    }

    var matching: NetworkProfile? {
        guard let c = current, !c.gatewayMAC.isEmpty else { return nil }
        return profiles.first { $0.gatewayMAC == c.gatewayMAC }
    }

    func refresh() async {
        current = await CurrentNetwork.detect()
    }

    /// Saves the given launch options as the profile of the current network.
    func saveCurrent(name: String, options: LaunchOptions) {
        guard let c = current else { return }
        let p = NetworkProfile(name: name, gatewayMAC: c.gatewayMAC, gatewayIP: c.gatewayIP, ssid: c.ssid,
                               interface: options.interface, port: options.port, startupCommands: options.startupCommands)
        if let i = profiles.firstIndex(where: { $0.gatewayMAC == c.gatewayMAC }) {
            var updated = p
            updated.id = profiles[i].id
            profiles[i] = updated
        } else {
            profiles.append(p)
        }
    }

    func delete(_ p: NetworkProfile) { profiles.removeAll { $0.id == p.id } }
}

extension LaunchOptions {
    mutating func apply(_ p: NetworkProfile) {
        interface = p.interface
        port = p.port
        startupCommands = p.startupCommands
    }
}
