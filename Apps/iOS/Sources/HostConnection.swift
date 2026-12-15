import Foundation
import OtoniCore
import UIKit
@preconcurrency import WebRTC

/// Connects to one Mac: races every known route (Wi-Fi, Tailscale, Bonjour, Cloudflare tunnel),
/// authenticates, then shows the screen as live WebRTC video, or as glance frames when no direct
/// path exists. Voice/keys always get through either way.
@MainActor
final class HostConnection: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting
        case authenticating
        case negotiating
        case streaming
        case failed(String)
    }

    enum Media: Equatable { case none, live, glance, relayed }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var media: Media = .none
    @Published private(set) var videoTrack: RTCVideoTrack?
    @Published private(set) var glanceImage: UIImage?
    @Published private(set) var hostInfo: HostInfo?
    @Published private(set) var roundTripMs: Int?
    @Published private(set) var notice: String?
    @Published private(set) var route: String?
    /// What Skydive is showing on the Mac (nil until the Mac reports it).
    @Published private(set) var skydive: SkydiveState?
    /// Whether the Mac's "Otoni Microphone" can take live voice.
    @Published private(set) var voice: VoiceStatus?
    private var voiceSeq = 0
    /// H.264 frames that arrive over the socket (tunnel/relay path).
    let videoSink = VideoSink()
    @Published private(set) var relayedVideoSize: CGSize?
    private var framesThisSecond = 0
    private var fpsWindowStart = Date()
    @Published private(set) var fps: Int?

    private(set) var host: PairedHost
    private let identity: ClientIdentity
    private var channel: WebSocketChannel?
    private var candidates: [WebSocketChannel] = []
    private var handshake: ClientHandshake?
    private var secure: SecureChannel?
    private var peer: ClientPeer?
    private var pingTimer: Timer?
    private var glanceTimer: Timer?
    private var userClosed = false
    private var attempt = 0

    init(host: PairedHost, identity: ClientIdentity) {
        self.host = host
        self.identity = identity
        videoSink.onNeedsKeyframe = { [weak self] in self?.sendSession(.requestKeyframe) }
    }

    var isActive: Bool {
        switch phase {
        case .idle, .failed: false
        default: true
        }
    }

    // MARK: Lifecycle

    func connect() {
        teardown()
        userClosed = false
        attempt += 1
        let thisAttempt = attempt
        if let latest = identity.hosts.first(where: { $0.id == host.id }) { host = latest }
        phase = .connecting

        var routes: [(String, WebSocketChannel)] = host.addresses.map { (Self.label(for: $0), WebSocketChannel(host: $0, port: host.port, queue: .main)) }
        // Bonjour finds the Mac on the LAN even after its IP changes. Skip it for tunnel-only hosts.
        if !host.addresses.isEmpty {
            routes.append(("Wi-Fi", WebSocketChannel(bonjourServiceName: host.id, queue: .main)))
        }
        if let t = host.tunnelURL, let url = URL(string: t) {
            routes.append(("Cloudflare", WebSocketChannel(url: url, queue: .main)))
        }
        if let base = host.relayURL.flatMap(URL.init(string:)), let id = host.relayHostId, let ticket = host.relayTicket,
           let url = Relay.connectURL(base: base, hostId: id) {
            routes.append(("Relay", WebSocketChannel(url: url, queue: .main, relayTicket: ticket)))
        }

        #if DEBUG
        // Testing: `defaults write com.glacierlabs.otoni.ios debugOnlyRoute Relay` forces a single route.
        if let only = UserDefaults.standard.string(forKey: "debugOnlyRoute"), !only.isEmpty {
            routes = routes.filter { $0.0 == only }
        }
        #endif
        var failures = 0
        for (label, ch) in routes {
            candidates.append(ch)
            ch.onState = { [weak self, weak ch] state in
                guard let self, let ch, self.attempt == thisAttempt else { return }
                switch state {
                case .ready where self.channel == nil:
                    self.adopt(ch, via: label)
                case .closed(let reason):
                    if self.channel === ch {
                        self.channelClosed(reason)
                    } else if self.channel == nil {
                        failures += 1
                        if failures == routes.count {
                            self.phase = .failed("Can't reach \(self.host.name). Make sure Otoni is open on the Mac and the Mac is awake.")
                        }
                    }
                default:
                    break
                }
            }
            ch.start()
        }
    }

    func disconnect() {
        userClosed = true
        sendSession(.bye(reason: nil))
        teardown()
        phase = .idle
    }

    private static func label(for address: String) -> String {
        if address.hasSuffix(".ts.net") { return "Tailscale" }
        let p = address.split(separator: ".").compactMap { Int($0) }
        if p.count == 4, p[0] == 100, (64...127).contains(p[1]) { return "Tailscale" }
        return "Wi-Fi"
    }

    private func adopt(_ ch: WebSocketChannel, via label: String) {
        channel = ch
        route = label
        for other in candidates where other !== ch {
            other.onState = nil
            other.close()
        }
        candidates = []
        phase = .authenticating

        let pairing = host.pendingInviteId.flatMap { id in host.pendingToken.map { ClientHandshake.Pairing(inviteId: id, token: $0) } }
        let hs = ClientHandshake(deviceId: identity.deviceId, deviceName: identity.deviceName, privateKey: identity.privateKey,
                                 hostId: host.id, hostPublicKey: host.publicKey, pairing: pairing)
        handshake = hs
        ch.onMessage = { [weak self] in self?.receive($0) }
        ch.send(hs.hello())
    }

    private func channelClosed(_ reason: String?) {
        let wasStreaming = phase == .streaming
        teardown()
        if userClosed { return }
        if case .failed = phase { return }
        phase = .failed(wasStreaming ? "Lost the connection to your Mac." : (reason ?? "Disconnected."))
    }

    private func teardown() {
        pingTimer?.invalidate()
        pingTimer = nil
        glanceTimer?.invalidate()
        glanceTimer = nil
        peer?.close()
        peer = nil
        videoTrack = nil
        glanceImage = nil
        relayedVideoSize = nil
        fps = nil
        videoSink.reset()
        media = .none
        for c in candidates { c.onState = nil; c.close() }
        candidates = []
        channel?.onState = nil
        channel?.close()
        channel = nil
        handshake = nil
        secure = nil
        roundTripMs = nil
    }

    // MARK: Signaling

    private func receive(_ message: WireMessage) {
        if secure == nil {
            guard let hs = handshake else { return }
            for step in hs.handle(message) {
                switch step {
                case .send(let m):
                    channel?.send(m)
                case .fail(let r):
                    var text = r.message ?? "Your Mac refused the connection (\(r.reason.rawValue))."
                    if r.reason == .inviteExpired || r.reason == .unpaired { text += " Pair again from Otoni on your Mac." }
                    phase = .failed(text)
                    userClosed = true
                    channel?.close()
                case .established(_, let name, let ch):
                    secure = ch
                    if host.pendingInviteId != nil || host.name != name {
                        host.pendingInviteId = nil
                        host.pendingToken = nil
                        host.name = name
                        identity.update(host)
                    }
                    phase = .negotiating
                    startPings()
                    sendSession(.startStream(StreamRequest()))
                    // No direct video path within a few seconds (strict NAT, cellular)? Use glance mode.
                    glanceTimer = Timer.scheduledTimer(withTimeInterval: 7, repeats: false) { [weak self] _ in
                        Task { @MainActor in
                            guard let self, self.media == .none, self.secure != nil else { return }
                            self.startGlance()
                        }
                    }
                }
            }
            return
        }
        guard case .sealed(let s) = message, let msg = try? secure?.open(s) else {
            phase = .failed("Got an invalid message from your Mac.")
            channel?.close()
            return
        }
        handle(msg)
    }

    private func handle(_ message: SessionMessage) {
        switch message {
        case .hostInfo(let info):
            hostInfo = info
            if !info.permissions.screenRecording { notice = "Open Otoni on your Mac and allow screen access." }
            else if !info.permissions.accessibility { notice = "Open Otoni on your Mac and allow it to click and type." }
        case .offer(let offer):
            let p = makePeer()
            Task {
                do { try await p.handleOffer(offer) } catch { startGlance() }
            }
        case .ice(let c):
            peer?.addCandidate(c)
        case .frame(let f):
            sendSession(.frameAck)
            let data = f.jpeg
            Task.detached(priority: .userInitiated) {
                let img = UIImage(data: data)?.preparingForDisplay()
                await MainActor.run { [weak self] in
                    guard let self, self.media == .glance, let img else { return }
                    self.glanceImage = img
                    self.phase = .streaming
                    self.countFrame()
                }
            }
        case .video(let chunk):
            sendSession(.frameAck)
            guard media == .relayed, videoSink.enqueue(chunk) else { return }
            if relayedVideoSize != videoSink.size { relayedVideoSize = videoSink.size }
            phase = .streaming
            countFrame()
        case .hostEvent(let e):
            handleHostEvent(e)
        case .bye(let reason):
            phase = .failed(reason ?? "Your Mac ended the session.")
            userClosed = true
            teardown()
        case .relayAccess(let access):
            host.relayURL = access.baseURL
            host.relayHostId = access.hostId
            host.relayTicket = access.ticket
            identity.update(host)
        case .answer, .startStream, .startGlance, .frameAck, .input, .requestKeyframe:
            break
        }
    }

    /// No direct WebRTC path: stream the screen over this (tunneled/relayed) socket instead.
    /// H.264 by default (smooth, ~2.5 Mbps); JPEG glance frames if the user picks "Low data".
    private func startGlance() {
        guard media != .glance, media != .relayed else { return }
        peer?.close()
        peer = nil
        videoTrack = nil
        videoSink.reset()
        let lowData = UserDefaults.standard.bool(forKey: "lowDataScreen")
        media = lowData ? .glance : .relayed
        sendSession(.startGlance(lowData ? GlanceRequest() : .socketVideo))
    }

    private func countFrame() {
        framesThisSecond += 1
        let elapsed = Date().timeIntervalSince(fpsWindowStart)
        if elapsed >= 1 {
            fps = Int((Double(framesThisSecond) / elapsed).rounded())
            framesThisSecond = 0
            fpsWindowStart = Date()
        }
    }

    private func makePeer() -> ClientPeer {
        peer?.close()
        let p = ClientPeer()
        peer = p
        p.onSignal = { [weak self] in self?.sendSession($0) }
        p.onVideoTrack = { [weak self] in self?.videoTrack = $0 }
        p.onState = { [weak self] state in
            guard let self, self.peer === p else { return }
            switch state {
            case .connected:
                self.media = .live
                self.glanceImage = nil
                self.phase = .streaming
            case .failed:
                self.startGlance()
            default:
                break
            }
        }
        p.onHostEvent = { [weak self] in self?.handleHostEvent($0) }
        return p
    }

    private func handleHostEvent(_ e: HostEvent) {
        switch e {
        case .pong(let t): roundTripMs = Int((Date().timeIntervalSince1970 - t) * 1000)
        case .notice(let n): notice = n
        case .cursor: break
        case .skydive(let st): skydive = st
        case .voice(let v): voice = v
        }
    }

    private func sendSession(_ message: SessionMessage) {
        guard var s = secure, let wire = try? s.seal(message) else { return }
        secure = s
        channel?.send(wire)
    }

    // MARK: Input

    /// Uses the WebRTC data channel when there is one, otherwise the (tunneled) signaling channel.
    func send(_ event: InputEvent) {
        if let peer, peer.isControlOpen {
            peer.send(event)
        } else {
            sendSession(.input(event))
        }
    }

    func dismissNotice() { notice = nil }

    // MARK: Voice

    func beginVoice() {
        voiceSeq = 0
        send(.voice(.begin(sampleRate: VoiceStreamer.sampleRate)))
    }

    func sendVoice(_ pcm: Data) {
        voiceSeq += 1
        send(.voice(.chunk(seq: voiceSeq, pcm: pcm)))
    }

    func endVoice() {
        send(.voice(.end))
    }

    private func startPings() {
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.send(.ping(sentAt: Date().timeIntervalSince1970)) }
        }
    }
}
