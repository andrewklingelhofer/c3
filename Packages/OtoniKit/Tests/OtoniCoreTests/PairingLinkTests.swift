import Foundation
import XCTest
@testable import OtoniCore

final class PairingLinkTests: XCTestCase {
    private let invite = PairingInvite(hostId: "mac", hostName: "Office Mac", hostPublicKey: Data(repeating: 7, count: 32),
                                       inviteId: "test", token: Data(repeating: 1, count: 32), port: 7420,
                                       addresses: ["192.168.1.2", "100.64.12.34"])

    func testDirectPairingOnly() throws {
        XCTAssertEqual(invite.url.scheme, "c3direct")
        XCTAssertEqual(PairingInvite(url: invite.url), invite)
        let url = invite.url.absoluteString
        for change in [
            url + "&u=https://example.org", url + "&a=10.0.0.2",
            url.replacingOccurrences(of: "c3direct:", with: "c3remote:"),
            url.replacingOccurrences(of: "v=3", with: "v=2"),
            url.replacingOccurrences(of: "p=7420", with: "p=443")
        ] {
            XCTAssertNil(PairingInvite(url: try XCTUnwrap(URL(string: change))))
        }
    }

    func testPrivateRanges() {
        for address in ["10.1.2.3", "172.16.0.1", "172.31.255.254", "192.168.0.1"] {
            XCTAssertEqual(DirectRoute(address), .lan)
        }
        for address in ["100.64.0.1", "100.127.255.254"] {
            XCTAssertEqual(DirectRoute(address), .tailscale)
        }
    }

    func testInvalidAddressRejectsWholeInvite() {
        for address in ["127.0.0.1", "0.0.0.0", "8.8.8.8", "100.63.255.255", "100.128.0.0",
                        "172.15.0.1", "172.32.0.1", "169.254.1.1", "192.168.0.256", "10.0.0.01",
                        "10.0.0.1@host", "10.0.0.1:80", "10.1", "10..0.0.1", "host.ts.net",
                        "host.local", "ws://example.org", "::1", ""] {
            XCTAssertNil(DirectRoute(address), address)
            var changed = invite
            changed.addresses.append(address)
            XCTAssertNil(PairingInvite(url: changed.url), address)
        }
        var empty = invite
        empty.addresses = []
        XCTAssertNil(PairingInvite(url: empty.url))
    }
}
