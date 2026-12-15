import CryptoKit
import Foundation

/// Key material and proofs for pairing and connection auth.
///
/// Trust model:
/// - Each host and each client device has a long-lived X25519 key pair (stored in the Keychain).
/// - Pairing: the host shows a QR code containing its public key and a one-time token. The client
///   proves it saw the QR by MACing its own public key with the token. The host then pins the
///   client's public key. Nobody without the QR (a visual channel) can pair.
/// - Every connection: both sides derive K = HKDF(X25519(own, peer)) and prove knowledge of K
///   over fresh nonces (mutual auth). A per-connection session key then encrypts all signaling,
///   which protects the WebRTC DTLS fingerprints in the SDP from tampering.
public enum TetherCrypto {
    public static func randomBytes(_ count: Int) -> Data {
        var g = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &g) })
    }

    public static func longTermKey(
        privateKey: Curve25519.KeyAgreement.PrivateKey,
        peerPublicKey: Data,
        hostId: String,
        deviceId: String
    ) throws -> SymmetricKey {
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey)
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: peer)
        return shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data("tether-v1-longterm".utf8),
            sharedInfo: Data("\(hostId)|\(deviceId)".utf8),
            outputByteCount: 32
        )
    }

    public static func pairingProof(token: Data, clientPublicKey: Data, deviceId: String) -> Data {
        mac(key: SymmetricKey(data: token), clientPublicKey + Data(deviceId.utf8))
    }

    public static func handshakeProof(key: SymmetricKey, role: Role, clientNonce: Data, hostNonce: Data) -> Data {
        mac(key: key, Data(role.rawValue.utf8) + clientNonce + hostNonce)
    }

    public static func sessionKey(longTerm: SymmetricKey, clientNonce: Data, hostNonce: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: longTerm,
            salt: clientNonce + hostNonce,
            info: Data("tether-v1-session".utf8),
            outputByteCount: 32
        )
    }

    /// Constant-time comparison.
    public static func equal(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }

    static func mac(key: SymmetricKey, _ data: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: key))
    }

    public enum Role: String, Sendable { case host, client }
}

/// Encrypts/decrypts `SessionMessage`s after the handshake. Rejects replays and reordering.
public struct SecureChannel: Sendable {
    public enum Failure: Error { case replay, decrypt }

    private let key: SymmetricKey
    private let role: TetherCrypto.Role
    private var sendSeq: UInt64 = 0
    private var lastReceivedSeq: UInt64 = 0

    public init(key: SymmetricKey, role: TetherCrypto.Role) {
        self.key = key
        self.role = role
    }

    public mutating func seal(_ message: SessionMessage) throws -> WireMessage {
        sendSeq += 1
        let plaintext = try TetherCoding.encode(message)
        let box = try ChaChaPoly.seal(plaintext, using: key, authenticating: aad(sender: role, seq: sendSeq))
        return .sealed(.init(seq: sendSeq, box: box.combined))
    }

    public mutating func open(_ sealed: WireMessage.Sealed) throws -> SessionMessage {
        guard sealed.seq > lastReceivedSeq else { throw Failure.replay }
        let peer: TetherCrypto.Role = role == .host ? .client : .host
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed.box),
              let plaintext = try? ChaChaPoly.open(box, using: key, authenticating: aad(sender: peer, seq: sealed.seq))
        else { throw Failure.decrypt }
        lastReceivedSeq = sealed.seq
        return try TetherCoding.decode(SessionMessage.self, from: plaintext)
    }

    private func aad(sender: TetherCrypto.Role, seq: UInt64) -> Data {
        var be = seq.bigEndian
        return Data(sender.rawValue.utf8) + Data(bytes: &be, count: 8)
    }
}
