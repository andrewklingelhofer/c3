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

/// The Mac's persistent connection to the Otoni relay (Cloudflare Worker + Durable Object, see server/PROTOCOL.md).
/// Each phone that connects through the relay shows up as a `RelayChannel`.
@MainActor
final class RelayClient: ObservableObject {
    enum Status: Equatable { case off, connecting, online, failed(String) }

    @Published private(set) var status: Status = .off
    @Published private(set) var baseURL: String = UserDefaults.standard.string(forKey: "relayURL") ?? TetherConstants.defaultRelayURL ?? ""

    /// Saves a new relay URL and reconnects (once, on submit; not per keystroke). Empty = relay off.
    /// Returns false for something that isn't an http(s) URL.
    @discardableResult
    func setBaseURL(_ raw: String, restartIfRunning running: Bool) -> Bool {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !v.isEmpty {
            guard let u = URL(string: v), ["https", "http"].contains(u.scheme?.lowercased() ?? ""), u.host != nil else { return false }
        }
        guard v != baseURL else { return true }
        baseURL = v
        UserDefaults.standard.set(v, forKey: "relayURL")
        if running { restart() }
        return true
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
                    if t.closeCode.rawValue == 4000 {
                        // The relay keeps one connection per Mac identity; another copy of Otoni (a second build,
                        // or this Mac's identity on another Mac) just took over. Don't fight it every 2 s.
                        self.replaced()
                    } else {
                        self.disconnected(e.localizedDescription)
                    }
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
            let ch = RelayChannel(cid: cid, deviceId: obj["deviceId"] as? String, relay: self)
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

    private func replaced() {
        task = nil
        pingTimer?.invalidate()
        channels.values.forEach { $0.remoteClosed() }
        channels.removeAll()
        status = .failed("Another copy of Otoni is using the relay. Retrying in 5 min…")
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self] in
            guard let self, gen == self.generation else { return }
            self.start()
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
        let data = KeychainKey.loadOrCreate(service: "dev.tether.host-signing-key", account: "ed25519", label: "Otoni relay identity") {
            Curve25519.Signing.PrivateKey().rawRepresentation
        }
        return (try? Curve25519.Signing.PrivateKey(rawRepresentation: data)) ?? Curve25519.Signing.PrivateKey()
    }
}

/// One phone connected through the relay.
final class RelayChannel: SignalingChannel {
    let cid: String
    /// The device the relay checked the ticket for. The handshake must authenticate this same device.
    let deviceId: String?
    private weak var relay: RelayClient?
    var onState: ((WebSocketChannel.State) -> Void)?
    var onMessage: ((WireMessage) -> Void)?
    var peerKey: String { "relay" } // the relay rate-limits per IP itself
    private var closed = false

    init(cid: String, deviceId: String?, relay: RelayClient) {
        self.cid = cid
        self.deviceId = deviceId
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
