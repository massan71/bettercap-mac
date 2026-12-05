import Foundation

/// Wire protocol between the app and the privileged helper.
/// One JSON request per connection, one JSON response back.
public enum HelperConstants {
    public static let label = "net.sangalli.BettercapMac.helper"
    public static let version = 1
    public static let socketPath = "/var/run/net.sangalli.BettercapMac.helper.sock"
    public static let helperPath = "/Library/PrivilegedHelperTools/net.sangalli.BettercapMac.helper"
    public static let plistPath = "/Library/LaunchDaemons/net.sangalli.BettercapMac.helper.plist"
    public static let supportDir = "/Library/Application Support/BettercapMac"
    public static var bettercapPath: String { supportDir + "/bettercap" }
    public static var logPath: String { supportDir + "/bettercap.log" }
}

public struct HelperRequest: Codable {
    public enum Op: String, Codable { case status, start, stop }
    public var op: Op
    public var interface: String?
    public var port: Int?
    public var commands: [String]?

    public init(op: Op, interface: String? = nil, port: Int? = nil, commands: [String]? = nil) {
        self.op = op
        self.interface = interface
        self.port = port
        self.commands = commands
    }
}

public struct HelperResponse: Codable {
    public var ok: Bool
    public var error: String?
    public var version: Int
    public var running: Bool
    public var pid: Int32?
    public var port: Int?
    public var username: String?
    public var password: String?
    public var bettercapVersion: String?

    public init(ok: Bool, error: String? = nil, running: Bool = false, pid: Int32? = nil,
                port: Int? = nil, username: String? = nil, password: String? = nil, bettercapVersion: String? = nil) {
        self.ok = ok
        self.error = error
        self.version = HelperConstants.version
        self.running = running
        self.pid = pid
        self.port = port
        self.username = username
        self.password = password
        self.bettercapVersion = bettercapVersion
    }
}

/// Minimal blocking Unix-socket helpers shared by both sides.
public enum UnixSocket {
    public static func address(_ path: String) -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.prefix(buf.count - 1).enumerated() { buf[i] = b }
        }
        return addr
    }

    /// Reads until newline or EOF (max 1 MiB).
    public static func readLine(_ fd: Int32) -> Data {
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while data.count < 1 << 20 {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
            if buf[..<n].contains(10) { break }
        }
        if let nl = data.firstIndex(of: 10) { data = data[..<nl] }
        return data
    }

    public static func writeAll(_ fd: Int32, _ data: Data) {
        var d = data
        d.append(10)
        d.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { return }
                off += n
            }
        }
    }
}
