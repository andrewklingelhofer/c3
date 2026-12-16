// Compile with the app's HostConnection and OtoniCore messages. These stand-ins
// exercise lifecycle timing and dispatch only, never cryptography or real media.
import Foundation

protocol ObservableObject {}
@propertyWrapper struct Published<T> { var wrappedValue: T }
struct UIImage {
    init?(data: Data) {}
    func preparingForDisplay() -> UIImage? { self }
}
struct UIApplication {
    static let shared = UIApplication()
    enum State { case active }
    var applicationState = State.active
}
struct UIScreen {
    static let main = UIScreen()
    var maximumFramesPerSecond = 60
}
class VideoSink {
    var onNeedsKeyframe: (() -> Void)?
    var readyForDisplay = true
    var size = CGSize.zero
    func reset() {}
    func enqueue(_ chunk: VideoChunk) -> Bool { true }
}
struct PairedHost {
    var id = "mac", name = "mac", publicKey = Data(), port: UInt16 = 7420, addresses = ["192.168.1.12", "100.86.0.10"]
    var pendingInviteId: String?, pendingToken: Data?
}
class ClientIdentity {
    var hosts: [PairedHost] = []
    let deviceId = "id", deviceName = "device", privateKey = Data()
    func update(_ h: PairedHost) {}
}
class WebSocketChannel {
    static var opened = [WebSocketChannel]()
    enum State {
        case ready, connecting
        case closed(String?)
    }
    var onState: ((State) -> Void)?, onMessage: ((WireMessage) -> Void)?
    let address: String
    private(set) var closed = false
    init?(host: String, port: UInt16, queue: DispatchQueue) {
        guard port == 7420 else { return nil }
        address = host
    }
    func start() { Self.opened.append(self) }
    func close() { closed = true }
    func send(_ message: WireMessage) {}
}
struct SecureChannel {
    static var sent = [SessionMessage]()
    static var next = SessionMessage.frameAck
    mutating func seal(_ msg: SessionMessage) throws -> WireMessage {
        Self.sent.append(msg)
        return .auth(.init(proof: Data()))
    }
    mutating func open(_ m: WireMessage.Sealed) throws -> SessionMessage { Self.next }
}
class ClientHandshake {
    struct Pairing {
        let inviteId: String
        let token: Data
    }
    init(
        deviceId: String, deviceName: String, privateKey: Data, hostId: String, hostPublicKey: Data, pairing: Pairing?
    ) {}
    enum Step {
        case established(String, String, SecureChannel)
        case send(WireMessage)
        case fail(WireMessage.Rejected)
    }
    func hello() -> WireMessage { .auth(.init(proof: Data())) }
    func handle(_ m: WireMessage) -> [Step] {
        if case .rejected(let r) = m { return [.fail(r)] }
        return [.established("mac", "mac", SecureChannel())]
    }
}
@main struct Run {
    @MainActor static func main() async throws {
        let identity = ClientIdentity()
        var bad = PairedHost()
        bad.addresses = ["example.org", "1.1.1.1", "127.0.0.1"]
        let blocked = HostConnection(host: bad, identity: identity)
        blocked.connect()
        precondition(!blocked.isActive && WebSocketChannel.opened.isEmpty)
        UserDefaults.standard.set(true, forKey: "tailscaleOnly")
        var local = PairedHost()
        local.addresses = ["192.168.1.10"]
        let localOnly = HostConnection(host: local, identity: identity)
        localOnly.connect()
        precondition(!localOnly.isActive && WebSocketChannel.opened.isEmpty)
        let travel = HostConnection(host: PairedHost(), identity: identity)
        travel.connect()
        precondition(WebSocketChannel.opened.map(\.address) == ["100.86.0.10"])
        travel.disconnect()
        WebSocketChannel.opened.removeAll()
        UserDefaults.standard.removeObject(forKey: "tailscaleOnly")
        print("Travel mode excludes LAN and refuses to fall back when Tailscale is absent")

        let c = HostConnection(host: PairedHost(), identity: identity)
        c.connect()
        precondition(WebSocketChannel.opened.map(\.address) == ["192.168.1.12", "100.86.0.10"])
        let lan = WebSocketChannel.opened[0]
        let ch = WebSocketChannel.opened[1]
        ch.onState?(.ready)
        precondition(c.route == "Tailscale" && lan.closed)
        c.send(.key(key: .named(.escape), modifiers: []))
        precondition(SecureChannel.sent.isEmpty)
        ch.onMessage?(.auth(.init(proof: Data())))
        precondition(c.phase == .negotiating && c.media == .live)
        guard case .startGlance(let request) = SecureChannel.sent.first, request.codec == .h264 else {
            fatalError("Expected H.264 immediately on the authenticated socket")
        }
        print("Direct address filtering, Tailscale selection and H.264 startup passed")
        SecureChannel.next = .video(
            .init(seq: 1, data: Data(), keyframe: true, parameterSets: nil, width: 1, height: 1, ptsMicros: 1))
        ch.onMessage?(.sealed(.init(seq: 1, box: Data())))
        try await Task.sleep(for: .milliseconds(40))
        precondition(c.phase == .streaming)
        let key = InputEvent.key(key: .named(.escape), modifiers: [])
        c.send(key)
        precondition(SecureChannel.sent.last == .input(key))
        let oldHandler = ch.onMessage
        ch.onState?(.closed(nil))
        precondition(c.retryNumber == 1)
        try await Task.sleep(for: .milliseconds(250))
        let next = WebSocketChannel.opened.last!
        precondition(next !== ch && c.phase == .connecting)
        next.onState?(.ready)
        oldHandler?(.rejected(.init(reason: .badProof)))
        precondition(c.phase == .authenticating)
        next.onMessage?(.rejected(.init(reason: .unpaired)))
        precondition(!c.allowAutomaticConnect && !c.isActive)
        c.connect()
        let third = WebSocketChannel.opened.last!
        third.onState?(.ready)
        third.onMessage?(.auth(.init(proof: Data())))
        third.onState?(.closed(nil))
        c.disconnect()
        let n = WebSocketChannel.opened.count
        try await Task.sleep(for: .milliseconds(300))
        precondition(c.phase == .idle && WebSocketChannel.opened.count == n)
        print("Recovery, stale channel, authentication rejection and explicit disconnect passed")

        // Exercise repeated handoffs without a clock or network dependency for video.
        // Each new transport still waits for the production retry timer.
        let cycles = Int(ProcessInfo.processInfo.environment["OTONI_TEST_HANDOFFS"] ?? "1") ?? 1
        UserDefaults.standard.set(true, forKey: "lowDataScreen")
        defer { UserDefaults.standard.removeObject(forKey: "lowDataScreen") }
        c.connect()
        var route = WebSocketChannel.opened.last!
        for i in 0...max(0, cycles) {
            route.onState?(.ready)
            route.onMessage?(.auth(.init(proof: Data())))
            precondition(c.media == .glance)
            SecureChannel.next = .frame(.init(jpeg: Data([1]), width: 1, height: 1))
            route.onMessage?(.sealed(.init(seq: 1, box: Data())))
            let deadline = ContinuousClock.now + .seconds(1)
            while c.phase != .streaming && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            precondition(c.phase == .streaming && c.retryNumber == 0)
            if i == cycles { break }
            c.send(.pointerMove(x: 0.7, y: 0.4))
            route.onState?(.closed(nil))
            let sent = SecureChannel.sent.count
            let timeout = ContinuousClock.now + .seconds(1)
            while WebSocketChannel.opened.last === route && ContinuousClock.now < timeout {
                try await Task.sleep(for: .milliseconds(5))
            }
            precondition(WebSocketChannel.opened.last !== route)
            route = WebSocketChannel.opened.last!
            precondition(SecureChannel.sent.count == sent)
        }
        c.disconnect()
        print("Completed \(cycles) simulated handoffs without replaying motion")
    }
}
