import Foundation
import CoreBluetooth
import Observation

/// A BLE device seen by the app's own CoreBluetooth scanner.
/// bettercap's ble.recon does not work on macOS (it talks to a private
/// Bluetooth XPC service that no longer answers), so the app scans natively.
struct NativeBLEDevice: Identifiable, Hashable {
    let id: UUID
    var name: String
    var rssi: Int
    var firstSeen: Date
    var lastSeen: Date
    var connectable: Bool
    var companyID: Int?
    var manufacturerData: Data?
    var txPower: Int?
    var services: [String]

    var displayName: String { name.isEmpty ? "—" : name }
    var vendor: String { companyID.map(BLECompanies.name) ?? "" }
    var identifier: String { id.uuidString }
    var servicesText: String { services.joined(separator: ", ") }
    var manufacturerHex: String {
        (manufacturerData ?? Data()).map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
@Observable
final class BLEScanner: NSObject {
    static let shared = BLEScanner()

    var devices: [UUID: NativeBLEDevice] = [:]
    var isScanning = false
    var stateText = ""
    var ttl: TimeInterval = 60

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var wantScan = false
    @ObservationIgnored private var pruneTask: Task<Void, Never>?

    var sortedDevices: [NativeBLEDevice] { devices.values.sorted { $0.rssi > $1.rssi } }

    func start() {
        wantScan = true
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        } else {
            beginIfReady()
        }
        pruneTask?.cancel()
        pruneTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self else { return }
                let cutoff = Date().addingTimeInterval(-self.ttl)
                self.devices = self.devices.filter { $0.value.lastSeen > cutoff }
            }
        }
    }

    func stop() {
        wantScan = false
        central?.stopScan()
        isScanning = false
        pruneTask?.cancel()
        pruneTask = nil
    }

    func clear() { devices = [:] }

    private func beginIfReady() {
        guard let central, wantScan, central.state == .poweredOn else { return }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        isScanning = true
    }

    fileprivate func update(state: CBManagerState) {
        switch state {
        case .poweredOn: stateText = ""
        case .poweredOff: stateText = "Il Bluetooth è spento."
        case .unauthorized: stateText = "Permesso Bluetooth negato: abilitalo in Impostazioni di Sistema › Privacy e sicurezza › Bluetooth."
        case .unsupported: stateText = "Questo Mac non supporta il Bluetooth LE."
        case .resetting: stateText = "Il Bluetooth si sta riavviando…"
        default: stateText = "Stato Bluetooth sconosciuto."
        }
        if state == .poweredOn { beginIfReady() } else { isScanning = false }
    }

    fileprivate func discovered(_ p: CBPeripheral, adv: [String: Any], rssi: Int) {
        guard rssi != 127 else { return } // 127 = RSSI not available
        let now = Date()
        var d = devices[p.identifier] ?? NativeBLEDevice(
            id: p.identifier, name: "", rssi: rssi, firstSeen: now, lastSeen: now,
            connectable: false, companyID: nil, manufacturerData: nil, txPower: nil, services: [])
        d.rssi = rssi
        d.lastSeen = now
        if let n = (adv[CBAdvertisementDataLocalNameKey] as? String) ?? p.name, !n.isEmpty { d.name = n }
        if let c = adv[CBAdvertisementDataIsConnectable] as? NSNumber { d.connectable = c.boolValue }
        if let tx = adv[CBAdvertisementDataTxPowerLevelKey] as? NSNumber { d.txPower = tx.intValue }
        if let m = adv[CBAdvertisementDataManufacturerDataKey] as? Data {
            d.manufacturerData = m
            if m.count >= 2 { d.companyID = Int(m[m.startIndex]) | Int(m[m.startIndex + 1]) << 8 }
        }
        if let s = adv[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
            d.services = Array(Set(d.services + s.map(\.uuidString))).sorted()
        }
        devices[p.identifier] = d
    }
}

extension BLEScanner: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated { self.update(state: state) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let r = RSSI.intValue
        nonisolated(unsafe) let adv = advertisementData
        nonisolated(unsafe) let p = peripheral
        MainActor.assumeIsolated { self.discovered(p, adv: adv, rssi: r) }
    }
}

/// A few common Bluetooth SIG company identifiers.
enum BLECompanies {
    static let table: [Int: String] = [
        0x004C: "Apple", 0x0006: "Microsoft", 0x0075: "Samsung", 0x00E0: "Google",
        0x0087: "Garmin", 0x0157: "Huami", 0x038F: "Xiaomi", 0x027D: "Huawei",
        0x0059: "Nordic Semiconductor", 0x000D: "Texas Instruments", 0x0131: "Cypress",
        0x02E5: "Espressif", 0x0499: "Ruuvi", 0x0822: "Adafruit", 0x05A7: "Sonos",
        0x0171: "Amazon", 0x01DA: "Logitech", 0x00D2: "Dialog Semiconductor",
        0x0310: "SGL Italia", 0x0003: "IBM", 0x000F: "Broadcom", 0x0046: "MediaTek",
        0x0002: "Intel", 0x001D: "Qualcomm", 0x0078: "Nike", 0x009E: "Bose",
        0x00C4: "LG Electronics", 0x012D: "Sony", 0x0BDA: "Tile", 0x067C: "Tile",
        0x0301: "Polar", 0x0110: "Nippon Seiki", 0x0030: "ST Microelectronics",
    ]

    static func name(_ id: Int) -> String {
        table[id] ?? String(format: "0x%04X", id)
    }
}
