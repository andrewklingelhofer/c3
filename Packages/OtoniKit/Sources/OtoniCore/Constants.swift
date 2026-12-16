import Foundation

public enum OtoniConstants {
    public static let protocolVersion = 3
    public static let defaultPort: UInt16 = 7420
    public static let urlScheme = "c3direct"
    public static let pairingInviteLifetime: TimeInterval = 10 * 60
}

/// Limit the app to private IPv4 and the shared range used by Tailscale.
/// An address is a routing hint only. Each device must still prove its key.
public enum DirectRoute: String, Sendable {
    case lan = "LAN"
    case tailscale = "Tailscale"

    public init?(_ address: String) {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        // Reject alternate spellings, URL components and host names before opening a socket.
        let bytes = parts.compactMap { UInt8($0) }
        guard bytes.count == 4, bytes.map({ String($0) }).joined(separator: ".") == address else { return nil }
        switch (bytes[0], bytes[1]) {
        case (10, _), (172, 16...31), (192, 168): self = .lan
        case (100, 64...127): self = .tailscale
        default: return nil
        }
    }
}
