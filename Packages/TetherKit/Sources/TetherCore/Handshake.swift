import CryptoKit
import Foundation

/// Storage the host handshake needs. Implemented by the Mac app (Keychain + Application Support).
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

    public init(hostId: String, hostName: String, privateKey: Curve25519.KeyAgreement.PrivateKey, store: HostTrustStore) {
        self.hostId = hostId
        self.hostName = hostName
        self.privateKey = privateKey
        self.store = store
    }

    public func handle(_ message: WireMessage) -> [HandshakeStep] {
        guard !isFinished else { return [.fail(.init(reason: .internalError))] }
        switch message {
        case .hello(let h) where hello == nil:
            guard h.protocolVersion == TetherConstants.protocolVersion else {
                return finish(.init(reason: .versionMismatch, message: "Host speaks v\(TetherConstants.protocolVersion)"))
            }
            guard h.nonce.count >= 16, !h.deviceId.isEmpty else { return finish(.init(reason: .badProof)) }

            if let p = h.pairing {
                guard let token = store.inviteToken(id: p.inviteId) else {
                    return finish(.init(reason: .inviteExpired, message: "Pairing code expired. Show a new QR on the Mac."))
                }
                let expected = TetherCrypto.pairingProof(token: token, clientPublicKey: p.clientPublicKey, deviceId: h.deviceId)
                guard TetherCrypto.equal(expected, p.proof) else { return finish(.init(reason: .badProof)) }
                store.consumeInvite(id: p.inviteId)
                store.trust(deviceId: h.deviceId, deviceName: h.deviceName, publicKey: p.clientPublicKey)
                pairedNow = true
            }

            guard let clientKey = store.publicKey(forDevice: h.deviceId),
                  let k = try? TetherCrypto.longTermKey(privateKey: privateKey, peerPublicKey: clientKey, hostId: hostId, deviceId: h.deviceId)
            else { return finish(.init(reason: .unpaired, message: "This device isn't paired with \(hostName).")) }

            hello = h
            longTermKey = k
            hostNonce = TetherCrypto.randomBytes(32)
            let proof = TetherCrypto.handshakeProof(key: k, role: .host, clientNonce: h.nonce, hostNonce: hostNonce)
            return [.send(.challenge(.init(hostId: hostId, hostName: hostName, nonce: hostNonce, proof: proof)))]

        case .auth(let a):
            guard let h = hello, let k = longTermKey else { return finish(.init(reason: .badProof)) }
            let expected = TetherCrypto.handshakeProof(key: k, role: .client, clientNonce: h.nonce, hostNonce: hostNonce)
            guard TetherCrypto.equal(expected, a.proof) else { return finish(.init(reason: .badProof)) }
            isFinished = true
            let sk = TetherCrypto.sessionKey(longTerm: k, clientNonce: h.nonce, hostNonce: hostNonce)
            return [.established(peerId: h.deviceId, peerName: h.deviceName, channel: SecureChannel(key: sk, role: .host))]

        default:
            return finish(.init(reason: .badProof, message: "Unexpected message during handshake"))
        }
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
    private let clientNonce = TetherCrypto.randomBytes(32)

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
                proof: TetherCrypto.pairingProof(token: $0.token, clientPublicKey: pub, deviceId: deviceId)
            )
        }
        return .hello(.init(deviceId: deviceId, deviceName: deviceName, nonce: clientNonce, pairing: pr))
    }

    public func handle(_ message: WireMessage) -> [HandshakeStep] {
        switch message {
        case .challenge(let c):
            guard c.hostId == expectedHostId,
                  let k = try? TetherCrypto.longTermKey(privateKey: privateKey, peerPublicKey: hostPublicKey, hostId: expectedHostId, deviceId: deviceId)
            else { return [.fail(.init(reason: .badProof, message: "Host identity mismatch"))] }
            let expected = TetherCrypto.handshakeProof(key: k, role: .host, clientNonce: clientNonce, hostNonce: c.nonce)
            guard TetherCrypto.equal(expected, c.proof) else {
                return [.fail(.init(reason: .badProof, message: "Host failed to prove its identity"))]
            }
            let proof = TetherCrypto.handshakeProof(key: k, role: .client, clientNonce: clientNonce, hostNonce: c.nonce)
            let sk = TetherCrypto.sessionKey(longTerm: k, clientNonce: clientNonce, hostNonce: c.nonce)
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
