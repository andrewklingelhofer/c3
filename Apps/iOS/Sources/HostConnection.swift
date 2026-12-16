import Combine
import Foundation
import OtoniCore
import UIKit

/// Start one encrypted screen and control session over LAN or Tailscale.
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

    enum Media: Equatable { case none, live, glance }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var media: Media = .none
    @Published private(set) var glanceImage: UIImage?
    @Published private(set) var hostInfo: HostInfo?
    @Published private(set) var roundTripMs: Int?
    @Published private(set) var notice: String?
    @Published private(set) var route: String?
    let videoSink = VideoSink()
    @Published private(set) var videoSize: CGSize?
    private var framesThisSecond = 0
    private var fpsWindowStart = Date()
    @Published private(set) var fps: Int?

    private(set) var host: PairedHost
    private let identity: ClientIdentity
    private var channel: WebSocketChannel?
    private var candidates: [WebSocketChannel] = []
    private var handshake: ClientHandshake?
    private var secure: SecureChannel?
    private var pingTimer: Timer?
    private var lastPong = DispatchTime.now()
    private var deadline: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var policy = SessionPolicy()
    private var recovering = false
    private var pairingRetries = 0
    private let mic = MicStreamer()
    private var audioSeq = 0
    /// The phone's microphone is streaming to the Mac.
    @Published private(set) var micLive = false
    private let speaker = MacSoundPlayer()
    /// The Mac's sound plays on this phone. Remembered between connections.
    @Published private(set) var soundOn = UserDefaults.standard.bool(forKey: "macSound")
    /// Set by the trackpad view from the screen it is shown on; paces batched pointer motion.
    var maximumFramesPerSecond = 60
    private var startedAt = DispatchTime.now()
    @Published private(set) var firstFrameMs: Int?
    @Published private(set) var selectedDisplay: UInt32?
    @Published private(set) var authenticationMs: Int?
    private var activeLowData = false

    @Published private(set) var retryNumber = 0
    private var motion = MotionBatch()
    private var motionTask: Task<Void, Never>?
    private var jpegBusy = false
    private var latestJPEG: Data?
    private(set) var allowAutomaticConnect = true
    private(set) var attempt = 0
    private var displayProbe: Task<Void, Never>?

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

    func selectDisplay(_ display: DisplayInfo) {
        guard hostInfo?.supportsDisplaySelection == true,
              hostInfo?.displays.contains(display) == true else { return }
        selectedDisplay = display.isMain ? nil : display.id
        connect()
    }

    func connect() {
        pairingRetries = 0
        recovering = false
        policy.recovered()
        retryNumber = 0
        allowAutomaticConnect = true
        beginAttempt()
    }

    private func beginAttempt() {
        teardown()
        startedAt = .now()
        firstFrameMs = nil
        authenticationMs = nil
        activeLowData = UserDefaults.standard.bool(forKey: "lowDataScreen")
        let thisAttempt = attempt
        if host.pendingInviteId == nil, let latest = identity.hosts.first(where: { $0.id == host.id }) { host = latest }
        phase = .connecting

        let tailscaleOnly = UserDefaults.standard.bool(forKey: "tailscaleOnly")
        let routes: [(String, WebSocketChannel)] = host.addresses.compactMap { address in
            guard let route = DirectRoute(address), !tailscaleOnly || route == .tailscale,
                  let socket = WebSocketChannel(host: address, port: host.port, queue: .main) else { return nil }
            return (route.rawValue, socket)
        }
        guard !routes.isEmpty else {
            phase = .failed(tailscaleOnly
                ? "This code has no Tailscale address. Connect the Mac to Tailscale and scan a new code."
                : "No direct address. Start Wi-Fi or Tailscale and scan a new code on the Mac.")
            return
        }
        after(7) { $0.transportLost("No route responded. Check Wi-Fi or Tailscale.") }
        let total = routes.count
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
                        if failures == total {
                            self.transportLost("Can't reach \(self.host.name). Check the network and make sure C3 is open.")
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
        allowAutomaticConnect = false
        sendSession(.bye(reason: nil))
        teardown()
        phase = .idle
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
        ch.onMessage = { [weak self, weak ch] message in
            guard let self, let ch, self.channel === ch else { return }
            self.receive(message)
        }
        deadline?.cancel()
        if pairing == nil {
            after(6) { $0.transportLost("The Mac did not finish authentication.") }
        } else {
            after(120) { $0.transportLost("Pairing timed out. Scan a new code on the Mac.") }
        }
        ch.send(hs.hello())
    }

    private func after(_ seconds: Double, perform: @escaping @MainActor (HostConnection) -> Void) {
        deadline?.cancel()
        let token = attempt
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.attempt == token else { return }
            perform(self)
        }
    }

    private func channelClosed(_ reason: String?) {
        if !allowAutomaticConnect { teardown(); return }
        transportLost(reason ?? "Lost the connection to your Mac.")
    }

    private func transportLost(_ reason: String) {
        let canRetry = (recovering || secure != nil) && host.pendingInviteId == nil
        if host.pendingInviteId != nil, pairingRetries < 3 {
            // iOS drops the socket when C3 leaves the foreground. If the Mac allowed this device meanwhile,
            // the same hello now signs in; if not, the Mac's answer ends the retries.
            pairingRetries += 1
            teardown()
            phase = .connecting
            let token = attempt
            retry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.attempt == token else { return }
                guard UIApplication.shared.applicationState == .active else {
                    self.phase = .failed("Approve this device on your Mac, then open C3 again.")
                    return
                }
                self.beginAttempt()
            }
            return
        }
        if host.pendingInviteId != nil { allowAutomaticConnect = false }
        teardown()
        guard canRetry, allowAutomaticConnect, let delay = policy.retryDelay() else {
            retryNumber = 0
            phase = .failed(reason)
            return
        }
        recovering = true
        retryNumber = policy.retries
        phase = .connecting
        let token = attempt
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay * Double.random(in: 0.9...1.1)))
            guard !Task.isCancelled, let self, self.attempt == token else { return }
            guard UIApplication.shared.applicationState == .active else {
                self.phase = .failed("Reconnect when C3 is active.")
                return
            }
            self.beginAttempt()
        }
    }

    private func teardown() {
        attempt &+= 1
        deadline?.cancel()
        deadline = nil
        retry?.cancel()
        retry = nil
        motionTask?.cancel()
        motionTask = nil
        motion = MotionBatch()
        displayProbe?.cancel()
        displayProbe = nil
        jpegBusy = false
        latestJPEG = nil
        pingTimer?.invalidate()
        pingTimer = nil
        mic.stop()
        micLive = false
        speaker.stop()
        hostInfo = nil
        notice = nil
        route = nil
        framesThisSecond = 0
        fpsWindowStart = Date()
        glanceImage = nil
        videoSize = nil
        fps = nil
        videoSink.reset()
        media = .none
        for c in candidates { c.onState = nil; c.close() }
        candidates = []
        channel?.onMessage = nil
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
                    if r.reason == .inviteExpired || r.reason == .unpaired { text += " Pair again from C3 on your Mac." }
                    phase = .failed(text)
                    allowAutomaticConnect = false
                    teardown()
                    return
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
                    authenticationMs = Int((DispatchTime.now().uptimeNanoseconds - startedAt.uptimeNanoseconds) / 1_000_000)
                    startGlance()
                }
            }
            return
        }
        guard case .sealed(let s) = message, let msg = try? secure?.open(s) else {
            phase = .failed("Got an invalid message from your Mac.")
            allowAutomaticConnect = false
            teardown()
            return
        }
        handle(msg)
    }

    private func handle(_ message: SessionMessage) {
        switch message {
        case .hostInfo(let info):
            hostInfo = info
            if let selectedDisplay, !info.displays.contains(where: { $0.id == selectedDisplay }) {
                self.selectedDisplay = nil
                notice = "The selected display is unavailable. Reconnect to use the main display."
            }
            if !info.permissions.screenRecording { notice = "Open C3 on your Mac and allow screen access." }
            else if !info.permissions.accessibility { notice = "Open C3 on your Mac and allow it to click and type." }
        case .frame(let f):
            guard media == .glance else { return }
            if jpegBusy {
                if latestJPEG != nil { sendSession(.frameAck) }
                latestJPEG = f.jpeg
            } else {
                decodeJPEG(f.jpeg)
            }
        case .video(let chunk):
            guard media == .live else { return }
            sendSession(.frameAck)
            guard videoSink.enqueue(chunk) else { return }
            if videoSize != videoSink.size { videoSize = videoSink.size }
            if phase != .streaming, displayProbe == nil {
                displayProbe = Task { [weak self] in
                    while !Task.isCancelled {
                        guard let self, self.media == .live else { return }
                        if self.videoSink.readyForDisplay {
                            self.frameReady(.live)
                            return
                        }
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                }
            }
            countFrame()
        case .hostEvent(let e):
            handleHostEvent(e)
        case .bye(let reason):
            phase = .failed(reason ?? "Your Mac ended the session.")
            allowAutomaticConnect = false
            teardown()
        case .audio(let chunk):
            if soundOn, chunk.isSupported { speaker.play(chunk) }
        case .startGlance, .frameAck, .input, .requestKeyframe, .hostAudio:
            break
        }
    }

    private func decodeJPEG(_ data: Data) {
        jpegBusy = true
        let token = attempt
        Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) {
                UIImage(data: data)?.preparingForDisplay()
            }.value
            guard let self, attempt == token, media == .glance else { return }
            sendSession(.frameAck)
            if let image {
                glanceImage = image
                frameReady(.glance)
                countFrame()
            }
            jpegBusy = false
            if let next = latestJPEG {
                latestJPEG = nil
                decodeJPEG(next)
            }
        }
    }

    private func frameReady(_ kind: Media) {
        guard secure != nil, phase != .streaming, media == kind else { return }
        deadline?.cancel()
        retryNumber = 0
        policy.recovered()
        recovering = false
        if firstFrameMs == nil {
            firstFrameMs = Int((DispatchTime.now().uptimeNanoseconds - startedAt.uptimeNanoseconds) / 1_000_000)
        }
        phase = .streaming
    }

    /// Stream H.264 over the same encrypted channel, or use JPEG snapshots on request.
    private func startGlance() {
        media = activeLowData ? .glance : .live
        let sharp = UserDefaults.standard.object(forKey: "sharpVideo") as? Bool ?? true
        var request = activeLowData ? GlanceRequest() : sharp ? .sharpVideo : .socketVideo
        request.displayId = selectedDisplay
        request.adaptive = !activeLowData && (UserDefaults.standard.object(forKey: "adaptiveVideo") as? Bool ?? true)
        sendSession(.startGlance(request))
        if soundOn { sendSession(.hostAudio(true)) }
        after(5) { $0.transportLost("The Mac did not send a usable screen. Check Screen Recording access.") }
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

    private func handleHostEvent(_ e: HostEvent) {
        switch e {
        case .pong(let t):
            lastPong = .now()
            roundTripMs = Int((Date().timeIntervalSince1970 - t) * 1000)
        case .notice(let n): notice = n
        case .cursor: break
        }
    }

    private func sendSession(_ message: SessionMessage) {
        guard var s = secure, let wire = try? s.seal(message) else { return }
        secure = s
        channel?.send(wire)
    }

    // MARK: Mac sound

    func setSound(_ on: Bool) {
        soundOn = on
        UserDefaults.standard.set(on, forKey: "macSound")
        if !on { speaker.stop() }
        sendSession(.hostAudio(on))
    }

    // MARK: Microphone

    /// Starts or stops sending this phone's microphone to the Mac. Audio only flows while the screen is live.
    func setMic(_ on: Bool) {
        guard on != micLive else { return }
        guard on else {
            mic.stop()
            micLive = false
            return
        }
        guard secure != nil, phase == .streaming else { return }
        let token = attempt
        Task { [weak self] in
            guard await MicStreamer.requestPermission() else {
                self?.notice = "Allow microphone access for C3 in Settings to talk to your Mac."
                return
            }
            guard let self, self.attempt == token, self.secure != nil else { return }
            do {
                try self.mic.start { [weak self] pcm in
                    guard let self, self.micLive, self.secure != nil else { return }
                    self.audioSeq += 1
                    self.sendSession(.audio(AudioChunk(seq: self.audioSeq, pcm: pcm)))
                }
                self.micLive = true
            } catch {
                self.notice = "Could not start the microphone: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Input

    func send(_ event: InputEvent) {
        guard secure != nil, phase == .streaming else { return }
        switch event {
        case .pointerMove, .scroll:
            motion.append(event).forEach(transmit)
            guard motionTask == nil else { return }
            let interval = 1.0 / Double(max(60, maximumFramesPerSecond))
            motionTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self else { return }
                motionTask = nil
                motion.flush().forEach(transmit)
            }
        default:
            motion.append(event).forEach(transmit)
        }
    }

    private func transmit(_ event: InputEvent) {
        sendSession(.input(event))
    }

    func dismissNotice() { notice = nil }

    private func startPings() {
        pingTimer?.invalidate()
        lastPong = .now()
        let token = attempt
        pingTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.attempt == token, self.secure != nil else { return }
                if UIApplication.shared.applicationState != .active {
                    self.lastPong = .now()
                    return
                }
                if DispatchTime.now().uptimeNanoseconds - self.lastPong.uptimeNanoseconds > 9_000_000_000 {
                    self.transportLost("Your Mac stopped responding.")
                    return
                }
                self.send(.ping(sentAt: Date().timeIntervalSince1970))
            }
        }
    }
}
