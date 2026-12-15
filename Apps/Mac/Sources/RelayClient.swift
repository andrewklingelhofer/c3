import CryptoKit
import Foundation
import Network
import Security
import TetherCore

/// Anything ClientSession can run the Otoni handshake over: a direct WebSocket or a relayed phone.
protocol SignalingChannel: AnyObject {
    var onState: ((WebSocketChannel.State) -> Void)? { get set }
    var onMessage: ((WireMessage) -> Void)? { get set }
    /// Used for rate limiting failed handshakes.
    var peerKey: String { get }
    func start()
    func send(_ message: WireMessage)
    func close()
}

extension WebSocketChannel: SignalingChannel {
    var peerKey: String {
        if case .hostPort(let host, _) = connection.endpoint { return "\(host)" }
        return "\(connection.endpoint)"
    }
}

/// The Mac's persistent connection to the Otoni relay (Cloudflare Worker + Durable Object, see docs/RELAY.md).
/// Each phone that connects through the relay shows up as a `RelayChannel`.
@MainActor
final class RelayClient: ObservableObject {
    enum Status: Equatable { case off, connecting, online, failed(String) }

    @Published private(set) var status: Status = .off
    @Published var baseURL: String = UserDefaults.standard.string(forKey: "relayURL") ?? TetherConstants.defaultRelayURL ?? "" {
        didSet {
            UserDefaults.standard.set(baseURL, forKey: "relayURL")
            restart()
        }
    }

    let signingKey = RelayClient.loadOrCreateSigningKey()
    var hostId: String { Relay.hostId(for: signingKey.publicKey.rawRepresentation) }
    var onChannel: ((RelayChannel) -> Void)?

    private var task: URLSessionWebSocketTask?
    private var channels: [String: RelayChannel] = [:]
    private var pingTimer: Timer?
    private var attempts = 0
    private var generation = 0

    var isConfigured: Bool { URL(string: baseURL)?.host != nil }

    func start() {
        guard isConfigured, task == nil else {
            if !isConfigured { status = .off }
            return
        }
        generation += 1
        let gen = generation
        status = .connecting
        guard let base = URL(string: baseURL),
              var c = URLComponents(url: base.appendingPathComponent("v1/host/\(hostId)"), resolvingAgainstBaseURL: false),
              let query = try? Relay.hostAuthQuery(key: signingKey)
        else { status = .failed("Invalid relay URL"); return }
        c.scheme = base.scheme == "http" ? "ws" : "wss"
        c.queryItems = query
        guard let url = c.url else { status = .failed("Invalid relay URL"); return }

        let t = URLSession.shared.webSocketTask(with: url)
        t.maximumMessageSize = 8 << 20
        task = t
        t.resume()
        receive(t, gen)
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sendEnvelope(["t": "ping"]) }
        }
        // URLSession doesn't report "open"; treat the first successful send as online.
        t.send(.string(#"{"t":"ping"}"#)) { [weak self] err in
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                if err == nil { self.status = .online; self.attempts = 0 }
            }
        }
    }

    func stop() {
        generation += 1
        pingTimer?.invalidate()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        channels.values.forEach { $0.remoteClosed() }
        channels.removeAll()
        status = .off
    }

    func restart() {
        stop()
        start()
    }

    /// A ticket that lets one phone reach this Mac through the relay (30 days, revocable).
    func ticket(for deviceId: String) -> String? {
        try? Relay.ticket(key: signingKey, deviceId: deviceId)
    }

    func access(for deviceId: String) -> RelayAccess? {
        guard isConfigured, let t = ticket(for: deviceId) else { return nil }
        return RelayAccess(baseURL: baseURL, hostId: hostId, ticket: t)
    }

    func revoke(_ deviceId: String) {
        sendEnvelope(["t": "revoke", "deviceId": deviceId])
    }

    // MARK: Channel plumbing

    fileprivate func send(cid: String, text: String) {
        sendEnvelope(["t": "msg", "cid": cid, "d": text])
    }

    fileprivate func close(cid: String) {
        channels[cid] = nil
        sendEnvelope(["t": "close", "cid": cid])
    }

    private func sendEnvelope(_ obj: [String: String]) {
        guard let task, let data = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: data, encoding: .utf8) else { return }
        task.send(.string(s)) { _ in }
    }

    private func receive(_ t: URLSessionWebSocketTask, _ gen: Int) {
        t.receive { [weak self] result in
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                switch result {
                case .failure(let e):
                    self.disconnected(e.localizedDescription)
                case .success(let msg):
                    var text: String?
                    switch msg {
                    case .string(let s): text = s
                    case .data(let d): text = String(data: d, encoding: .utf8)
                    @unknown default: break
                    }
                    if let text { self.handle(text) }
                    self.receive(t, gen)
                }
            }
        }
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["t"] as? String else { return }
        let cid = obj["cid"] as? String ?? ""
        switch type {
        case "open":
            let ch = RelayChannel(cid: cid, relay: self)
            channels[cid] = ch
            onChannel?(ch)
        case "msg":
            if let d = obj["d"] as? String { channels[cid]?.deliver(d) }
        case "close":
            channels.removeValue(forKey: cid)?.remoteClosed()
        default:
            break // pong, errors
        }
    }

    private func disconnected(_ reason: String) {
        task = nil
        pingTimer?.invalidate()
        channels.values.forEach { $0.remoteClosed() }
        channels.removeAll()
        attempts += 1
        let delay = min(60.0, pow(2.0, Double(min(attempts, 6))))
        status = .failed("\(reason) Retrying in \(Int(delay))s…")
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, gen == self.generation else { return }
            self.start()
        }
    }

    private static func loadOrCreateSigningKey() -> Curve25519.Signing.PrivateKey {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.tether.host-signing-key",
            kSecAttrAccount as String: "ed25519",
        ]
        var q = base
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
           let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) { return key }
        let key = Curve25519.Signing.PrivateKey()
        var add = base
        add[kSecValueData as String] = key.rawRepresentation
        add[kSecAttrLabel as String] = "Otoni relay identity"
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemDelete(base as CFDictionary)
        SecItemAdd(add as CFDictionary, nil)
        return key
    }
}

/// One phone connected through the relay.
final class RelayChannel: SignalingChannel {
    let cid: String
    private weak var relay: RelayClient?
    var onState: ((WebSocketChannel.State) -> Void)?
    var onMessage: ((WireMessage) -> Void)?
    var peerKey: String { "relay" } // the relay rate-limits per IP itself
    private var closed = false

    init(cid: String, relay: RelayClient) {
        self.cid = cid
        self.relay = relay
    }

    func start() { onState?(.ready) }

    func send(_ message: WireMessage) {
        guard !closed, let data = try? TetherCoding.encode(message), let s = String(data: data, encoding: .utf8) else { return }
        Task { @MainActor in relay?.send(cid: cid, text: s) }
    }

    func close() {
        guard !closed else { return }
        Task { @MainActor in relay?.close(cid: cid) }
        remoteClosed()
    }

    func deliver(_ text: String) {
        guard !closed, let data = text.data(using: .utf8), let m = try? TetherCoding.decode(WireMessage.self, from: data) else { return }
        onMessage?(m)
    }

    func remoteClosed() {
        guard !closed else { return }
        closed = true
        onState?(.closed(nil))
        onState = nil
        onMessage = nil
    }
}
