import XCTest
@testable import HelperShared

final class CommandPolicyTests: XCTestCase {
    func testAllowsCommonStartupCommands() {
        for c in [
            "net.recon on", "net.probe off", "net.sniff on", "arp.spoof on", "ble.recon on",
            "set net.sniff.interface en0", "set arp.spoof.targets 192.168.1.0/24",
            "set arp.spoof.fullduplex true", "set net.sniff.verbose false", "set mac.changer.address 00:11:22:33:44:55",
            "wifi.recon.channel 1,6,11", "wifi.recon aa:bb:cc:dd:ee:ff", "wifi.deauth all",
            "syn.scan 192.168.1.1 1 1000", "events.ignore endpoint.lost", "sleep 2", "get net.*",
            "net.show", "  net.recon    on  ",
        ] {
            XCTAssertNil(CommandPolicy.rejectionReason(c), c)
        }
    }

    func testRejectsEscalationPaths() {
        for c in [
            "!id", "! /bin/sh -c 'touch /tmp/x'", "include /Users/x/evil.cap", "/Users/x/evil",
            "evil", "net.recon foo", "set api.rest.address 0.0.0.0", "set api.rest.port 1",
            "set net.sniff.output /etc/sudoers", "set events.stream.output /etc/x",
            "set events.stream.output.rotate true", "set wifi.handshakes.file /etc/x",
            "set http.proxy.script /tmp/x.js", "set ticker.commands !id", "ticker on",
            "events.on endpoint.new !id", "caplets.update", "api.rest on", "http.server on",
            "net.recon on; !id", "net.recon on\n!id", "set tcp.proxy.script x", "hid.inject aa x y",
            "set zerogod.advertise /tmp/x.yml", "set c2.channel.output x", "set $ x",
        ] {
            XCTAssertNotNil(CommandPolicy.rejectionReason(c), c)
        }
    }

    func testLimitsCount() {
        XCTAssertNotNil(CommandPolicy.firstRejected(Array(repeating: "net.show", count: CommandPolicy.maxCommands + 1)))
        XCTAssertNil(CommandPolicy.firstRejected(["set net.sniff.interface en0", "net.recon on"]))
    }
}
