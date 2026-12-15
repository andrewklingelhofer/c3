import CryptoKit
import XCTest
@testable import TetherCore

final class MemoryTrustStore: HostTrustStore {
    var devices: [String: Data] = [:]
    var invites: [String: Data] = [:]
    func publicKey(forDevice deviceId: String) -> Data? { devices[deviceId] }
    func inviteToken(id: String) -> Data? { invites[id] }
    func consumeInvite(id: String) { invites[id] = nil }
    func trust(deviceId: String, deviceName: String, publicKey: Data) { devices[deviceId] = publicKey }
}

final class HandshakeTests: XCTestCase {
    let hostKey = Curve25519.KeyAgreement.PrivateKey()
    let clientKey = Curve25519.KeyAgreement.PrivateKey()

    /// Runs both state machines against each other. Returns the two channels on success.
    func run(_ host: HostHandshake, _ client: ClientHandshake) -> (SecureChannel?, SecureChannel?, WireMessage.Rejected?) {
        var hostChannel: SecureChannel?
        var clientChannel: SecureChannel?
        var toHost: [WireMessage] = [client.hello()]
        while let m = toHost.first {
            toHost.removeFirst()
            for step in host.handle(m) {
                switch step {
                case .fail(let r): return (nil, nil, r)
                case .established(_, _, let ch): hostChannel = ch
                case .send(let out):
                    for cs in client.handle(out) {
                        switch cs {
                        case .send(let back): toHost.append(back)
                        case .established(_, _, let ch): clientChannel = ch
                        case .fail(let r): return (nil, nil, r)
                        }
                    }
                }
            }
        }
        return (hostChannel, clientChannel, nil)
    }

    func testPairThenReconnect() throws {
        let store = MemoryTrustStore()
        let token = TetherCrypto.randomBytes(32)
        store.invites["inv1"] = token
        let pub = hostKey.publicKey.rawRepresentation

        // First connection pairs.
        let (h1, c1, r1) = run(
            HostHandshake(hostId: "host", hostName: "Mac", privateKey: hostKey, store: store),
            ClientHandshake(deviceId: "phone", deviceName: "iPhone", privateKey: clientKey, hostId: "host", hostPublicKey: pub,
                            pairing: .init(inviteId: "inv1", token: token))
        )
        XCTAssertNil(r1)
        XCTAssertNotNil(h1)
        XCTAssertNotNil(c1)
        XCTAssertNil(store.invites["inv1"], "invite must be single use")

        // Secure channel round-trip.
        var host = try XCTUnwrap(h1), client = try XCTUnwrap(c1)
        guard case .sealed(let s) = try client.seal(.bye(reason: "hi")) else { return XCTFail() }
        XCTAssertEqual(try host.open(s), .bye(reason: "hi"))
        XCTAssertThrowsError(try host.open(s), "replay must be rejected")

        // Second connection without pairing.
        let (h2, c2, r2) = run(
            HostHandshake(hostId: "host", hostName: "Mac", privateKey: hostKey, store: store),
            ClientHandshake(deviceId: "phone", deviceName: "iPhone", privateKey: clientKey, hostId: "host", hostPublicKey: pub, pairing: nil)
        )
        XCTAssertNil(r2)
        XCTAssertNotNil(h2)
        XCTAssertNotNil(c2)
    }

    func testUnpairedRejected() {
        let (_, _, r) = run(
            HostHandshake(hostId: "host", hostName: "Mac", privateKey: hostKey, store: MemoryTrustStore()),
            ClientHandshake(deviceId: "phone", deviceName: "iPhone", privateKey: clientKey, hostId: "host",
                            hostPublicKey: hostKey.publicKey.rawRepresentation, pairing: nil)
        )
        XCTAssertEqual(r?.reason, .unpaired)
    }

    func testWrongTokenRejected() {
        let store = MemoryTrustStore()
        store.invites["inv1"] = TetherCrypto.randomBytes(32)
        let (_, _, r) = run(
            HostHandshake(hostId: "host", hostName: "Mac", privateKey: hostKey, store: store),
            ClientHandshake(deviceId: "phone", deviceName: "iPhone", privateKey: clientKey, hostId: "host",
                            hostPublicKey: hostKey.publicKey.rawRepresentation,
                            pairing: .init(inviteId: "inv1", token: TetherCrypto.randomBytes(32)))
        )
        XCTAssertEqual(r?.reason, .badProof)
        XCTAssertTrue(store.devices.isEmpty)
    }

    func testImpostorHostRejected() {
        // Client paired with the real host key, but an impostor answers.
        let store = MemoryTrustStore()
        store.devices["phone"] = clientKey.publicKey.rawRepresentation
        let (_, _, r) = run(
            HostHandshake(hostId: "host", hostName: "Mac", privateKey: Curve25519.KeyAgreement.PrivateKey(), store: store),
            ClientHandshake(deviceId: "phone", deviceName: "iPhone", privateKey: clientKey, hostId: "host",
                            hostPublicKey: hostKey.publicKey.rawRepresentation, pairing: nil)
        )
        XCTAssertEqual(r?.reason, .badProof)
    }

    func testInviteURLRoundTrip() {
        let inv = PairingInvite(hostId: "h", hostName: "River's Mac", hostPublicKey: hostKey.publicKey.rawRepresentation,
                                inviteId: "i", token: TetherCrypto.randomBytes(32), port: 7420,
                                addresses: ["192.168.1.2", "100.64.0.1", "mac.tail.ts.net"])
        XCTAssertEqual(PairingInvite(url: inv.url), inv)
    }

    func testInputEventCoding() throws {
        let events: [InputEvent] = [
            .pointerButton(button: .left, down: true, x: 0.5, y: 0.25),
            .key(key: .named(.escape), modifiers: []),
            .key(key: .character("c"), modifiers: [.command]),
            .text("hello 👋", method: .type, submit: true),
            .action(.stopAgent),
        ]
        for e in events {
            XCTAssertEqual(try TetherCoding.decode(InputEvent.self, from: TetherCoding.encode(e)), e)
        }
    }

    func testRelayIdentity() throws {
        let key = Curve25519.Signing.PrivateKey()
        let id = Relay.hostId(for: key.publicKey.rawRepresentation)
        XCTAssertEqual(id.count, 26)
        XCTAssertEqual(Relay.base32(Data("foobar".utf8)), "mzxw6ytboi")
        let t = try Relay.ticket(key: key, deviceId: "phone")
        let parts = t.split(separator: ".")
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(key.publicKey.isValidSignature(Data(base64URLEncoded: String(parts[1]))!, for: Data(parts[0].utf8)))
        let q = try Relay.hostAuthQuery(key: key)
        XCTAssertEqual(q.map(\.name), ["pk", "ts", "sig"])
    }
}
