import Foundation

public enum OtoniConstants {
    /// Bumped on any breaking change to `WireMessage` / `SessionMessage` / `InputEvent`.
    public static let protocolVersion = 2
    /// Bonjour service type the Mac host advertises on the LAN.
    public static let bonjourServiceType = "_otoni._tcp"
    /// Default TCP port for the host's signaling WebSocket.
    public static let defaultPort: UInt16 = 7420
    /// URL scheme used for pairing links / QR codes.
    public static let urlScheme = "c3remote"
    /// Label of the WebRTC data channel that carries `InputEvent`s (client -> host)
    /// and `HostEvent`s (host -> client).
    public static let controlChannelLabel = "control"
    /// Pairing invites expire after this long.
    public static let pairingInviteLifetime: TimeInterval = 10 * 60
    /// Default relay (Cloudflare Worker + Durable Object, see server/), from the app's `OtoniRelayHost`
    /// Info.plist key, which comes from `OTONI_RELAY_HOST` in Config/Local.xcconfig. Nil when unset.
    /// The Mac can override it in its window.
    public static var defaultRelayURL: String? {
        guard let host = (Bundle.main.object(forInfoDictionaryKey: "OtoniRelayHost") as? String)?
            .trimmingCharacters(in: .whitespaces), !host.isEmpty else { return nil }
        return "https://\(host)"
    }
    /// Bundle identifier of the ChatGPT desktop app (Skydive lives inside it).
    public static let chatGPTBundleID = "com.openai.chat"
    /// The ChatGPT Mac app has shipped under both IDs (the Skydive-era build is `com.openai.codex`).
    public static let chatGPTBundleIDs = ["com.openai.chat", "com.openai.codex"]
}
