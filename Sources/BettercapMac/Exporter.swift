import AppKit
import UniformTypeIdentifiers

/// CSV / JSON export of what the app shows.
@MainActor
enum Exporter {
    static func save(_ text: String, name: String, type: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HHmm"
        return f.string(from: Date())
    }

    static func csv(_ header: [String], _ rows: [[String]]) -> String {
        func esc(_ s: String) -> String {
            s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        return ([header] + rows).map { $0.map(esc).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    static func iso(_ d: Date?) -> String { d.map { ISO8601DateFormatter().string(from: $0) } ?? "" }

    static func json<T: Encodable>(_ v: T) -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? String(data: e.encode(v), encoding: .utf8)) ?? "[]"
    }

    static func hosts(_ hosts: [Endpoint], traffic: [String: PacketQueue.Traffic], asJSON: Bool) {
        if asJSON {
            struct H: Encodable { var ip, ipv6, mac, hostname, alias, vendor, firstSeen, lastSeen: String; var sent, received: Int; var meta: JSONValue? }
            let list = hosts.map { h in
                H(ip: h.ip, ipv6: h.ipv6 ?? "", mac: h.macAddress, hostname: h.name, alias: h.aliasName, vendor: h.vendorName,
                  firstSeen: iso(h.firstSeenDate), lastSeen: iso(h.lastSeenDate),
                  sent: traffic[h.ip]?.sent ?? 0, received: traffic[h.ip]?.received ?? 0, meta: h.meta?["values"])
            }
            save(json(list), name: "host-\(stamp()).json", type: .json)
        } else {
            let rows = hosts.map { h in
                [h.ip, h.ipv6 ?? "", h.macAddress, h.name, h.aliasName, h.vendorName, iso(h.firstSeenDate), iso(h.lastSeenDate),
                 String(traffic[h.ip]?.sent ?? 0), String(traffic[h.ip]?.received ?? 0)]
            }
            save(csv(["ip", "ipv6", "mac", "hostname", "alias", "vendor", "first_seen", "last_seen", "bytes_sent", "bytes_received"], rows),
                 name: "host-\(stamp()).csv", type: .commaSeparatedText)
        }
    }

    static func wifi(_ aps: [WiFiStation]) {
        var rows: [[String]] = []
        for ap in aps {
            rows.append(["ap", ap.essid, ap.bssid, "", String(ap.channelValue), String(ap.rssiValue),
                         [ap.encryption, ap.cipher, ap.authentication].compactMap { $0 }.joined(separator: " "),
                         ap.vendorName, ap.hasHandshake ? "yes" : "no", iso(ap.lastSeenDate)])
            for c in ap.clients ?? [] {
                rows.append(["client", ap.essid, c.bssid, ap.bssid, String(c.channelValue), String(c.rssiValue), "",
                             c.vendorName, "", iso(c.lastSeenDate)])
            }
        }
        save(csv(["type", "essid", "mac", "ap_bssid", "channel", "rssi", "encryption", "vendor", "handshake", "last_seen"], rows),
             name: "wifi-\(stamp()).csv", type: .commaSeparatedText)
    }

    static func events(_ events: [BCEvent]) {
        struct E: Encodable { var tag: String; var time: String?; var data: JSONValue? }
        save(json(events.map { E(tag: $0.tag, time: $0.time, data: $0.data) }), name: "eventi-\(stamp()).json", type: .json)
    }

    static func sniffs(_ records: [SniffRecord]) {
        let rows = records.map { [iso($0.date), $0.protocolName, $0.from, $0.to, $0.message] }
        save(csv(["time", "protocol", "from", "to", "message"], rows), name: "sniffer-\(stamp()).csv", type: .commaSeparatedText)
    }

    static func ble(_ devices: [NativeBLEDevice]) {
        let rows = devices.map { [$0.identifier, $0.name, $0.vendor, String($0.rssi), $0.connectable ? "yes" : "no",
                                  $0.servicesText, $0.manufacturerHex, iso($0.firstSeen), iso($0.lastSeen)] }
        save(csv(["id", "name", "manufacturer", "rssi", "connectable", "services", "manufacturer_data", "first_seen", "last_seen"], rows),
             name: "ble-\(stamp()).csv", type: .commaSeparatedText)
    }

    /// Asks where bettercap (running as root) should write a pcap file.
    static func choosePcapPath() -> String? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "cattura-\(stamp()).pcap"
        panel.allowedContentTypes = [UTType(filenameExtension: "pcap") ?? .data]
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
