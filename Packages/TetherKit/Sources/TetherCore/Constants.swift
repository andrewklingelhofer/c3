import Foundation

public enum TetherConstants {
    /// Bumped on any breaking change to `WireMessage` / `SessionMessage` / `InputEvent`.
    public static let protocolVersion = 1
    /// Bonjour service type the Mac host advertises on the LAN.
    public static let bonjourServiceType = "_otoni._tcp"
    /// Default TCP port for the host's signaling WebSocket.
    public static let defaultPort: UInt16 = 7420
    /// URL scheme used for pairing links / QR codes.
    public static let urlScheme = "otoni"
    /// Label of the WebRTC data channel that carries `InputEvent`s (client -> host)
    /// and `HostEvent`s (host -> client).
    public static let controlChannelLabel = "control"
    /// Pairing invites expire after this long.
    public static let pairingInviteLifetime: TimeInterval = 10 * 60
    /// Default Otoni relay (Cloudflare Worker + Durable Object, see server/). The Mac can override it.
    public static let defaultRelayURL: String? = nil
    /// Bundle identifier of the ChatGPT desktop app (Skydive lives inside it).
    public static let chatGPTBundleID = "com.openai.chat"
    /// The ChatGPT Mac app has shipped under both IDs (the Skydive-era build is `com.openai.codex`).
    public static let chatGPTBundleIDs = ["com.openai.chat", "com.openai.codex"]
}
