import CryptoKit
import Foundation

/// Client-side helpers for the Otoni relay (Cloudflare Worker + Durable Object). See server/PROTOCOL.md.
///
/// The relay never sees plaintext: phones and the Mac still run Otoni's own handshake through it.
/// These helpers only cover the relay's *admission* control.
public enum Relay {
    /// Self-certifying host ID: lowercase base32 (RFC 4648, no padding) of sha256(Ed25519 public key), first 26 chars.
    public static func hostId(for signingPublicKey: Data) -> String {
        String(base32(Data(SHA256.hash(data: signingPublicKey))).prefix(26))
    }

    /// Query string the Mac uses to connect: `pk`, `ts`, `sig` over "tether-relay-host|<hostId>|<ts>".
    public static func hostAuthQuery(key: Curve25519.Signing.PrivateKey, now: Date = Date()) throws -> [URLQueryItem] {
        let pk = key.publicKey.rawRepresentation
        let id = hostId(for: pk)
        let ts = String(Int64(now.timeIntervalSince1970 * 1000))
        let sig = try key.signature(for: Data("tether-relay-host|\(id)|\(ts)".utf8))
        return [
            .init(name: "pk", value: pk.base64URLEncoded),
            .init(name: "ts", value: ts),
            .init(name: "sig", value: sig.base64URLEncoded),
        ]
    }

    /// A host-signed admission ticket for one phone: `b64url(JSON{hostId,deviceId,exp}).b64url(sig)`.
    public static func ticket(key: Curve25519.Signing.PrivateKey, deviceId: String, lifetime: TimeInterval = 30 * 86_400, now: Date = Date()) throws -> String {
        struct Body: Encodable { var hostId: String; var deviceId: String; var exp: Int64 }
        let body = Body(hostId: hostId(for: key.publicKey.rawRepresentation), deviceId: deviceId,
                        exp: Int64(now.addingTimeInterval(lifetime).timeIntervalSince1970 * 1000))
        let payload = try JSONEncoder().encode(body).base64URLEncoded
        let sig = try key.signature(for: Data(payload.utf8))
        return payload + "." + sig.base64URLEncoded
    }

    /// The phone's WebSocket URL for a host behind the relay.
    public static func connectURL(base: URL, hostId: String, ticket: String) -> URL? {
        var c = URLComponents(url: base.appendingPathComponent("v1/connect/\(hostId)"), resolvingAgainstBaseURL: false)
        c?.scheme = base.scheme == "http" ? "ws" : "wss"
        c?.queryItems = [.init(name: "ticket", value: ticket)]
        return c?.url
    }

    public static func base32(_ data: Data) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        var out = ""
        var buffer = 0, bits = 0
        for byte in data {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                out.append(alphabet[(buffer >> (bits - 5)) & 31])
                bits -= 5
            }
        }
        if bits > 0 { out.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return out
    }
}

/// Sent by the Mac over the encrypted channel after each successful handshake, so the phone can reach it
/// through the relay next time it's away from home.
public struct RelayAccess: Codable, Equatable, Sendable {
    public var baseURL: String
    public var hostId: String
    public var ticket: String
    public init(baseURL: String, hostId: String, ticket: String) {
        self.baseURL = baseURL
        self.hostId = hostId
        self.ticket = ticket
    }
}
