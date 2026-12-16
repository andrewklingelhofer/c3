import Foundation

/// What the Mac host encodes in its pairing QR code:
/// `c3direct://pair?v=3&id=…&n=…&k=…&i=…&t=…&p=7420&a=192.168.1.5,100.101.102.103`
///
/// Scanning it with the iPhone Camera opens the C3 app via the URL scheme.
public struct PairingInvite: Equatable, Sendable {
    public var hostId: String
    public var hostName: String
    /// Host's X25519 public key (raw 32 bytes).
    public var hostPublicKey: Data
    public var inviteId: String
    /// One-time secret, never sent over the network by either side.
    public var token: Data
    public var port: UInt16
    public var addresses: [String]

    public init(hostId: String, hostName: String, hostPublicKey: Data, inviteId: String, token: Data, port: UInt16, addresses: [String]) {
        self.hostId = hostId
        self.hostName = hostName
        self.hostPublicKey = hostPublicKey
        self.inviteId = inviteId
        self.token = token
        self.port = port
        self.addresses = addresses
    }

    public var url: URL {
        var c = URLComponents()
        c.scheme = OtoniConstants.urlScheme
        c.host = "pair"
        c.queryItems = [
            .init(name: "v", value: String(OtoniConstants.protocolVersion)),
            .init(name: "id", value: hostId),
            .init(name: "n", value: hostName),
            .init(name: "k", value: hostPublicKey.base64URLEncoded),
            .init(name: "i", value: inviteId),
            .init(name: "t", value: token.base64URLEncoded),
            .init(name: "p", value: String(port)),
            .init(name: "a", value: addresses.joined(separator: ",")),
        ]
        return c.url!
    }

    public init?(url: URL) {
        guard url.scheme == OtoniConstants.urlScheme, url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func q(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard q("v") == String(OtoniConstants.protocolVersion),
              Set(items.map(\.name)).count == items.count,
              Set(items.map(\.name)) == ["v", "id", "n", "k", "i", "t", "p", "a"],
              let id = q("id"), !id.isEmpty, let name = q("n"),
              let k = q("k").flatMap(Data.init(base64URLEncoded:)), k.count == 32,
              let inviteId = q("i"), !inviteId.isEmpty,
              let t = q("t").flatMap(Data.init(base64URLEncoded:)), t.count == 32,
              let port = q("p").flatMap(UInt16.init), port == OtoniConstants.defaultPort
        else { return nil }
        let addresses = (q("a") ?? "").split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard (1...16).contains(addresses.count), addresses.allSatisfy({ DirectRoute($0) != nil }) else { return nil }
        self.init(hostId: id, hostName: name, hostPublicKey: k, inviteId: inviteId, token: t, port: port, addresses: addresses)
    }
}

public extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded s: String) {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        self.init(base64Encoded: b)
    }
}
