import Foundation
import XCTest
@testable import OtoniCore

final class PairingLinkTests: XCTestCase {
    func testCurrentAndLegacyLinks() throws {
        let invite = PairingInvite(hostId: "mac", hostName: "Office Mac", hostPublicKey: Data(repeating: 7, count: 32),
                                   inviteId: "test", token: Data(repeating: 1, count: 32), port: 7420, addresses: ["192.168.1.2"])
        XCTAssertEqual(invite.url.scheme, "c3remote")
        XCTAssertEqual(PairingInvite(url: invite.url), invite)
        var link = try XCTUnwrap(URLComponents(url: invite.url, resolvingAgainstBaseURL: false))
        link.scheme = "otoni"
        XCTAssertEqual(PairingInvite(url: try XCTUnwrap(link.url)), invite)
        link.scheme = "https"
        XCTAssertNil(PairingInvite(url: try XCTUnwrap(link.url)))
    }
}
