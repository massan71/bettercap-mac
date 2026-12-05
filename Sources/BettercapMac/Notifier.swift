import Foundation
import UserNotifications
import Observation

/// Posts macOS notifications for new hosts (and optionally new WiFi networks).
@MainActor
@Observable
final class Notifier {
    static let shared = Notifier()

    var newHosts: Bool = UserDefaults.standard.object(forKey: "notifyNewHosts") as? Bool ?? true {
        didSet { UserDefaults.standard.set(newHosts, forKey: "notifyNewHosts"); if newHosts { requestAuthorization() } }
    }
    var newNetworks: Bool = UserDefaults.standard.bool(forKey: "notifyNewNetworks") {
        didSet { UserDefaults.standard.set(newNetworks, forKey: "notifyNewNetworks"); if newNetworks { requestAuthorization() } }
    }
    var authorizationDenied = false

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor in self.authorizationDenied = !granted }
        }
    }

    /// Events received right after connecting replay the session's history, so they are skipped.
    func handle(_ events: [BCEvent], since attached: Date) {
        let threshold = attached.addingTimeInterval(8)
        guard Date() > threshold else { return }
        let fresh = events.filter { ($0.date ?? Date()) > threshold }

        if newHosts {
            let hosts = fresh.filter { $0.tag == "endpoint.new" }
            if hosts.count > 3 {
                post(title: "\(hosts.count) nuovi host in rete", body: hosts.prefix(4).map(\.summary).joined(separator: "\n"))
            } else {
                for e in hosts {
                    let d = e.data
                    let name = [d?["hostname"]?.string, d?["vendor"]?.string].compactMap { $0 }.first { !$0.isEmpty }
                    post(title: "Nuovo host: \(d?["ipv4"]?.string ?? "?")",
                         body: [name, d?["mac"]?.string].compactMap { $0 }.joined(separator: " · "))
                }
            }
        }
        if newNetworks {
            let aps = fresh.filter { $0.tag == "wifi.ap.new" }
            for e in aps.prefix(3) {
                post(title: "Nuova rete WiFi: \(e.data?["hostname"]?.string ?? "nascosta")",
                     body: [e.data?["mac"]?.string, e.data?["encryption"]?.string].compactMap { $0 }.joined(separator: " · "))
            }
        }
    }

    private func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
