import Foundation
import OtoniCore

/// One phone on the main queue. Input and screen data share an authenticated socket.
final class ClientSession: Identifiable {
    enum Media: Equatable { case none, live, glance }

    let id = UUID()
    let channel: WebSocketChannel
    private let handshake: HostHandshake
    private var secure: SecureChannel?
    private var glance: GlanceStreamer?
    private var startup: Task<Void, Never>?
    /// "Allow?" prompt for a new device that just used a pairing code.
    private var approval: PairingApproval?
    private let injector: InputInjector
    private let hostInfo: () -> HostInfo
    private var micProblemSent = false
    /// The phone asked for the Mac's sound. Kept across screen restarts.
    private var wantsHostAudio = false

    private(set) var deviceId: String?
    private(set) var deviceName: String?
    private(set) var media: Media = .none

    var onAuthenticated: ((ClientSession) -> Void)?
    var onHandshakeFailed: ((ClientSession) -> Void)?
    var onChange: ((ClientSession) -> Void)?
    var onClosed: ((ClientSession) -> Void)?

    init(channel: WebSocketChannel, identity: HostIdentity, injector: InputInjector, hostInfo: @escaping () -> HostInfo) {
        self.channel = channel
        self.injector = injector
        self.hostInfo = hostInfo
        handshake = HostHandshake(hostId: identity.hostId, hostName: identity.hostName, privateKey: identity.privateKey, store: identity)
    }

    func start() {
        channel.onMessage = { [weak self] in self?.receive($0) }
        channel.onState = { [weak self] state in
            guard let self, case .closed = state else { return }
            self.orphanApproval()
            self.stopMedia()
            self.onClosed?(self)
        }
        channel.start()
        dropIfUnauthenticated()
    }

    /// Drop connections that never finish the handshake (the "Allow?" prompt has its own timeout).
    private func dropIfUnauthenticated() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            if let self, self.secure == nil, self.approval == nil { self.channel.close() }
        }
    }

    func disconnect(reason: String) {
        channel.onMessage = nil
        cancelApproval()
        stopMedia()
        send(.bye(reason: reason))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.channel.close() }
    }

    private func receive(_ message: WireMessage) {
        guard secure != nil else { return runHandshake(message) }
        guard case .sealed(let s) = message, let msg = try? secure?.open(s) else {
            channel.close()
            return
        }
        handle(msg)
    }

    private func runHandshake(_ message: WireMessage) {
        apply(handshake.handle(message))
        if let name = handshake.awaitingApproval, approval == nil { askApproval(name) }
    }

    private func askApproval(_ deviceName: String) {
        MainActor.assumeIsolated {
            let handshake = handshake
            approval = PairingApproval(deviceName: deviceName) { [weak self] allowed in
                // Allowing trusts the device even if its connection is gone; it signs in when it reconnects.
                let steps = handshake.approve(allowed)
                guard let self, self.approval != nil else {
                    Self.orphanedApproval = nil
                    return
                }
                self.approval = nil
                self.apply(steps)
                if allowed { self.dropIfUnauthenticated() }
            }
        }
    }

    /// The prompt of a phone that disconnected while the Mac was still asking (iOS drops the socket as soon
    /// as C3 leaves the foreground). Only the newest one is kept.
    @MainActor private static var orphanedApproval: PairingApproval?

    private func orphanApproval() {
        guard let a = approval else { return }
        approval = nil
        MainActor.assumeIsolated {
            Self.orphanedApproval?.cancel()
            Self.orphanedApproval = a
        }
    }

    private func cancelApproval() {
        guard let a = approval else { return }
        approval = nil
        MainActor.assumeIsolated { a.cancel() }
    }

    private func apply(_ steps: [HandshakeStep]) {
        for step in steps {
            switch step {
            case .send(let m):
                channel.send(m)
            case .fail(let r):
                channel.send(.rejected(r))
                onHandshakeFailed?(self)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.channel.close() }
            case .established(let peerId, let peerName, let ch):
                secure = ch
                deviceId = peerId
                deviceName = peerName
                send(.hostInfo(hostInfo())) // first, so the phone knows the Mac before any events
                onAuthenticated?(self)
            }
        }
    }

    private func handle(_ message: SessionMessage) {
        switch message {
        case .startGlance(let req):
            guard req.isSupported else {
                disconnect(reason: "Unsupported screen settings.")
                return
            }
            startGlance(req)
        case .frameAck:
            glance?.ack()
        case .requestKeyframe:
            glance?.requestKeyframe()
        case .input(let e):
            if case .ping(let t) = e { send(.hostEvent(.pong(sentAt: t))) } else if glance != nil { injector.handle(e) }
        case .audio(let chunk):
            guard chunk.isSupported else { return }
            if let problem = MainActor.assumeIsolated({ MicSink.shared.play(chunk) }), !micProblemSent {
                micProblemSent = true
                send(.hostEvent(.notice(problem)))
            }
        case .hostAudio(let on):
            wantsHostAudio = on
            glance?.sendsAudio = on
        case .bye:
            channel.close()
        case .hostInfo, .frame, .video, .hostEvent:
            break
        }
    }

    // MARK: Media

    private func startGlance(_ req: GlanceRequest) {
        stopMedia()
        guard Permissions.screenRecording else {
            disconnect(reason: "Screen Recording permission is not granted on the Mac.")
            return
        }
        let g = GlanceStreamer(request: req)
        glance = g
        media = req.codec == .h264 ? .live : .glance
        onChange?(self)
        g.onFailure = { [weak self, weak g] reason in
            guard let self, let g, self.glance === g else { return }
            self.disconnect(reason: reason)
        }
        g.onFrame = { [weak self, weak g] frame in
            guard let self, let g, self.glance === g else { return }
            self.send(.frame(frame))
        }
        g.onVideo = { [weak self, weak g] chunk in
            guard let self, let g, self.glance === g else { return }
            self.send(.video(chunk))
        }
        g.onAudio = { [weak self, weak g] chunk in
            guard let self, let g, self.glance === g else { return }
            self.send(.audio(chunk))
        }
        g.sendsAudio = wantsHostAudio
        injector.onNotice = { [weak self] text in DispatchQueue.main.async { self?.send(.hostEvent(.notice(text))) } }
        startup = Task { @MainActor in
            guard self.glance === g, !Task.isCancelled else { return }
            do { try await g.start(injector: injector) } catch {
                guard self.glance === g, !(error is CancellationError) else { return }
                self.disconnect(reason: "Could not start screen capture: \(error.localizedDescription)")
            }
        }
    }

    private func stopMedia() {
        startup?.cancel()
        startup = nil
        if let g = glance {
            g.stop()
            injector.reset() // release a button held mid-drag
        }
        glance = nil
        media = .none
    }

    private func send(_ message: SessionMessage) {
        guard var s = secure, let wire = try? s.seal(message) else { return }
        secure = s
        channel.send(wire)
    }
}
