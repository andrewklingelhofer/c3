import CryptoKit
import XCTest
@testable import OtoniCore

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
    /// `allow` answers the host's "Allow?" prompt for a new device; `prompted` records whether it was asked.
    func run(_ host: HostHandshake, _ client: ClientHandshake, allow: Bool = true,
             prompted: UnsafeMutablePointer<Bool>? = nil) -> (SecureChannel?, SecureChannel?, WireMessage.Rejected?) {
        var hostChannel: SecureChannel?
        var clientChannel: SecureChannel?
        var toHost: [WireMessage] = [client.hello()]
        while let m = toHost.first {
            toHost.removeFirst()
            var steps = host.handle(m)
            if host.awaitingApproval != nil {
                prompted?.pointee = true
                steps += host.approve(allow)
            }
            for step in steps {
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
        let token = OtoniCrypto.randomBytes(32)
        store.invites["inv1"] = token
        let pub = hostKey.publicKey.rawRepresentation

        // First connection pairs.
        var prompted1 = false
        let (h1, c1, r1) = run(
            HostHandshake(hostId: "host", hostName: "Mac", privateKey: hostKey, store: store),
            ClientHandshake(deviceId: "phone", deviceName: "iPhone", privateKey: clientKey, hostId: "host", hostPublicKey: pub,
                            pairing: .init(inviteId: "inv1", token: token)),
            prompted: &prompted1
        )
        XCTAssertTrue(prompted1, "a new device must be approved on the host")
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

    func testNewDeviceNeedsApproval() {
        let store = MemoryTrustStore()
        let token = OtoniCrypto.randomBytes(32)
        store.invites["inv1"] = token
        let host = HostHandshake(hostId: "host", hostName: "Mac", privateKey: hostKey, store: store)
        let client = ClientHandshake(deviceId: "phone", deviceName: "iPhone", privateKey: clientKey, hostId: "host",
                                     hostPublicKey: hostKey.publicKey.rawRepresentation, pairing: .init(inviteId: "inv1", token: token))
        XCTAssertTrue(host.handle(client.hello()).isEmpty, "must wait for the user before answering")
        XCTAssertEqual(host.awaitingApproval, "iPhone")
        XCTAssertTrue(store.devices.isEmpty, "not trusted before approval")
        XCTAssertNil(store.invites["inv1"], "invite is spent even while waiting")
        // Anything else while waiting ends the handshake.
        guard case .fail = host.handle(client.hello()).first else { return XCTFail() }
    }

    func testDeniedPairingNotTrusted() {
        let store = MemoryTrustStore()
        let token = OtoniCrypto.randomBytes(32)
        store.invites["inv1"] = token
        var prompted = false
        let (h, c, r) = run(
            HostHandshake(hostId: "host", hostName: "Mac", privateKey: hostKey, store: store),
            ClientHandshake(deviceId: "phone", deviceName: "iPhone", privateKey: clientKey, hostId: "host",
                            hostPublicKey: hostKey.publicKey.rawRepresentation, pairing: .init(inviteId: "inv1", token: token)),
            allow: false, prompted: &prompted
        )
        XCTAssertTrue(prompted)
        XCTAssertNil(h)
        XCTAssertNil(c)
        XCTAssertEqual(r?.reason, .unpaired)
        XCTAssertTrue(store.devices.isEmpty)
    }

    func testTrustedDeviceRepairsWithoutPrompt() {
        let store = MemoryTrustStore()
        store.devices["phone"] = clientKey.publicKey.rawRepresentation
        let token = OtoniCrypto.randomBytes(32)
        store.invites["inv1"] = token
        var prompted = false
        let (h, c, r) = run(
            HostHandshake(hostId: "host", hostName: "Mac", privateKey: hostKey, store: store),
            ClientHandshake(deviceId: "phone", deviceName: "iPhone", privateKey: clientKey, hostId: "host",
                            hostPublicKey: hostKey.publicKey.rawRepresentation, pairing: .init(inviteId: "inv1", token: token)),
            prompted: &prompted
        )
        XCTAssertFalse(prompted)
        XCTAssertNil(r)
        XCTAssertNotNil(h)
        XCTAssertNotNil(c)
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
        store.invites["inv1"] = OtoniCrypto.randomBytes(32)
        let (_, _, r) = run(
            HostHandshake(hostId: "host", hostName: "Mac", privateKey: hostKey, store: store),
            ClientHandshake(deviceId: "phone", deviceName: "iPhone", privateKey: clientKey, hostId: "host",
                            hostPublicKey: hostKey.publicKey.rawRepresentation,
                            pairing: .init(inviteId: "inv1", token: OtoniCrypto.randomBytes(32)))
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
                                inviteId: "i", token: OtoniCrypto.randomBytes(32), port: 7420,
                                addresses: ["192.168.1.2", "100.64.0.1"])
        XCTAssertEqual(PairingInvite(url: inv.url), inv)
    }

    func testDirectMediaAndKeyboardUseTheAuthenticatedChannel() throws {
        let store = MemoryTrustStore()
        store.devices["phone"] = clientKey.publicKey.rawRepresentation
        let (h, c, rejection) = run(
            HostHandshake(hostId: "host", hostName: "Mac", privateKey: hostKey, store: store),
            ClientHandshake(deviceId: "phone", deviceName: "iPhone", privateKey: clientKey, hostId: "host",
                            hostPublicKey: hostKey.publicKey.rawRepresentation, pairing: nil)
        )
        XCTAssertNil(rejection)
        var host = try XCTUnwrap(h), client = try XCTUnwrap(c)
        let video = SessionMessage.video(.init(seq: 1, data: Data([1, 2, 3]), keyframe: true,
                                                parameterSets: nil, width: 1600, height: 900, ptsMicros: 0))
        guard case .sealed(let frame) = try host.seal(video) else { return XCTFail() }
        XCTAssertEqual(try client.open(frame), video)
        for message in [SessionMessage.frameAck, .input(.text("hello 👋", submit: false)), .requestKeyframe] {
            guard case .sealed(let wire) = try client.seal(message) else { return XCTFail() }
            XCTAssertEqual(try host.open(wire), message)
        }
    }

    func testInputEventCoding() throws {
        let events: [InputEvent] = [
            .pointerButton(button: .left, down: true, x: 0.5, y: 0.25),
            .key(key: .named(.escape), modifiers: []),
            .key(key: .character("c"), modifiers: [.command]),
            .text("hello 👋", submit: true),
            .scroll(dx: 1, dy: -1),
        ]
        for e in events {
            XCTAssertEqual(try OtoniCoding.decode(InputEvent.self, from: OtoniCoding.encode(e)), e)
        }
    }
}
