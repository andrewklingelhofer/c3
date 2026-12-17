import CryptoKit
import Foundation

/// Storage the host handshake needs. Implemented by the Mac app (Keychain).
public protocol HostTrustStore: AnyObject {
    /// Pinned public key for a previously paired device.
    func publicKey(forDevice deviceId: String) -> Data?
    /// Token for an outstanding, unexpired pairing invite. Does not consume it.
    func inviteToken(id: String) -> Data?
    /// Invalidate an invite after successful use (single use).
    func consumeInvite(id: String)
    func trust(deviceId: String, deviceName: String, publicKey: Data)
}

public enum HandshakeStep {
    case send(WireMessage)
    /// Handshake done. The caller owns the secure channel from here on.
    case established(peerId: String, peerName: String, channel: SecureChannel)
    /// Send the message (if any) and close the connection.
    case fail(WireMessage.Rejected)
}

/// Host side of the connection handshake. One instance per incoming connection.
public final class HostHandshake {
    private let hostId: String
    private let hostName: String
    private let privateKey: Curve25519.KeyAgreement.PrivateKey
    private let store: HostTrustStore

    private var hello: WireMessage.Hello?
    private var hostNonce = Data()
    private var longTermKey: SymmetricKey?
    private var pairedNow = false
    private(set) public var isFinished = false
    /// A valid pairing request from a device this host doesn't know yet. While set, `handle` waits:
    /// the caller asks the user, then calls `approve(_:)`.
    private var pendingPairing: (hello: WireMessage.Hello, publicKey: Data)?
    /// Name of the new device waiting for `approve(_:)`, if any.
    public var awaitingApproval: String? { pendingPairing?.hello.deviceName }

    public init(hostId: String, hostName: String, privateKey: Curve25519.KeyAgreement.PrivateKey, store: HostTrustStore) {
        self.hostId = hostId
        self.hostName = hostName
        self.privateKey = privateKey
        self.store = store
    }

    public func handle(_ message: WireMessage) -> [HandshakeStep] {
        guard !isFinished else { return [.fail(.init(reason: .internalError))] }
        guard pendingPairing == nil else { return finish(.init(reason: .badProof, message: "Unexpected message during handshake")) }
        switch message {
        case .hello(let h) where hello == nil:
            guard h.protocolVersion == OtoniConstants.protocolVersion else {
                return finish(.init(reason: .versionMismatch, message: "Host speaks v\(OtoniConstants.protocolVersion)"))
            }
            guard h.nonce.count >= 16, !h.deviceId.isEmpty else { return finish(.init(reason: .badProof)) }

            if let p = h.pairing, let token = store.inviteToken(id: p.inviteId) {
                let expected = OtoniCrypto.pairingProof(token: token, clientPublicKey: p.clientPublicKey, deviceId: h.deviceId)
                guard OtoniCrypto.equal(expected, p.proof) else { return finish(.init(reason: .badProof)) }
                store.consumeInvite(id: p.inviteId)
                // A device already trusted with this key is just re-pairing; anything new needs the user's OK.
                guard store.publicKey(forDevice: h.deviceId) == p.clientPublicKey else {
                    pendingPairing = (h, p.clientPublicKey)
                    return []
                }
                store.trust(deviceId: h.deviceId, deviceName: h.deviceName, publicKey: p.clientPublicKey)
                pairedNow = true
            } else if let p = h.pairing, store.publicKey(forDevice: h.deviceId) != p.clientPublicKey {
                return finish(.init(reason: .inviteExpired, message: "Pairing code expired. Show a new QR on the Mac."))
            }
            // A code that is used up is fine for a device the user already allowed (the phone lost its
            // connection while the Mac was asking). The challenge below still makes it prove its key.
            return challenge(h)

        case .auth(let a):
            guard let h = hello, let k = longTermKey else { return finish(.init(reason: .badProof)) }
            let expected = OtoniCrypto.handshakeProof(key: k, role: .client, clientNonce: h.nonce, hostNonce: hostNonce)
            guard OtoniCrypto.equal(expected, a.proof) else { return finish(.init(reason: .badProof)) }
            isFinished = true
            let sk = OtoniCrypto.sessionKey(longTerm: k, clientNonce: h.nonce, hostNonce: hostNonce)
            return [.established(peerId: h.deviceId, peerName: h.deviceName, channel: SecureChannel(key: sk, role: .host))]

        default:
            return finish(.init(reason: .badProof, message: "Unexpected message during handshake"))
        }
    }

    /// The user's answer for `awaitingApproval`. Allowing trusts the device and continues the handshake.
    public func approve(_ allowed: Bool) -> [HandshakeStep] {
        guard !isFinished, let pending = pendingPairing else { return [.fail(.init(reason: .internalError))] }
        pendingPairing = nil
        guard allowed else { return finish(.init(reason: .unpaired, message: "Pairing wasn't allowed on \(hostName).")) }
        let h = pending.hello
        store.trust(deviceId: h.deviceId, deviceName: h.deviceName, publicKey: pending.publicKey)
        pairedNow = true
        return challenge(h)
    }

    private func challenge(_ h: WireMessage.Hello) -> [HandshakeStep] {
        guard let clientKey = store.publicKey(forDevice: h.deviceId),
              let k = try? OtoniCrypto.longTermKey(privateKey: privateKey, peerPublicKey: clientKey, hostId: hostId, deviceId: h.deviceId)
        else { return finish(.init(reason: .unpaired, message: "This device isn't paired with \(hostName).")) }

        hello = h
        longTermKey = k
        hostNonce = OtoniCrypto.randomBytes(32)
        let proof = OtoniCrypto.handshakeProof(key: k, role: .host, clientNonce: h.nonce, hostNonce: hostNonce)
        return [.send(.challenge(.init(hostId: hostId, hostName: hostName, nonce: hostNonce, proof: proof)))]
    }

    private func finish(_ r: WireMessage.Rejected) -> [HandshakeStep] {
        isFinished = true
        return [.fail(r)]
    }
}

/// Client side of the connection handshake.
public final class ClientHandshake {
    public struct Pairing {
        public var inviteId: String
        public var token: Data
        public init(inviteId: String, token: Data) {
            self.inviteId = inviteId
            self.token = token
        }
    }

    private let deviceId: String
    private let deviceName: String
    private let privateKey: Curve25519.KeyAgreement.PrivateKey
    private let expectedHostId: String
    private let hostPublicKey: Data
    private let pairing: Pairing?
    private let clientNonce = OtoniCrypto.randomBytes(32)

    public init(deviceId: String, deviceName: String, privateKey: Curve25519.KeyAgreement.PrivateKey,
                hostId: String, hostPublicKey: Data, pairing: Pairing?) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.privateKey = privateKey
        self.expectedHostId = hostId
        self.hostPublicKey = hostPublicKey
        self.pairing = pairing
    }

    public func hello() -> WireMessage {
        let pub = privateKey.publicKey.rawRepresentation
        let pr = pairing.map {
            WireMessage.PairingRequest(
                inviteId: $0.inviteId,
                clientPublicKey: pub,
                proof: OtoniCrypto.pairingProof(token: $0.token, clientPublicKey: pub, deviceId: deviceId)
            )
        }
        return .hello(.init(deviceId: deviceId, deviceName: deviceName, nonce: clientNonce, pairing: pr))
    }

    public func handle(_ message: WireMessage) -> [HandshakeStep] {
        switch message {
        case .challenge(let c):
            guard c.hostId == expectedHostId,
                  let k = try? OtoniCrypto.longTermKey(privateKey: privateKey, peerPublicKey: hostPublicKey, hostId: expectedHostId, deviceId: deviceId)
            else { return [.fail(.init(reason: .badProof, message: "Host identity mismatch"))] }
            let expected = OtoniCrypto.handshakeProof(key: k, role: .host, clientNonce: clientNonce, hostNonce: c.nonce)
            guard OtoniCrypto.equal(expected, c.proof) else {
                return [.fail(.init(reason: .badProof, message: "Host failed to prove its identity"))]
            }
            let proof = OtoniCrypto.handshakeProof(key: k, role: .client, clientNonce: clientNonce, hostNonce: c.nonce)
            let sk = OtoniCrypto.sessionKey(longTerm: k, clientNonce: clientNonce, hostNonce: c.nonce)
            return [
                .send(.auth(.init(proof: proof))),
                .established(peerId: c.hostId, peerName: c.hostName, channel: SecureChannel(key: sk, role: .client)),
            ]
        case .rejected(let r):
            return [.fail(r)]
        default:
            return [.fail(.init(reason: .badProof, message: "Unexpected message during handshake"))]
        }
    }
}
