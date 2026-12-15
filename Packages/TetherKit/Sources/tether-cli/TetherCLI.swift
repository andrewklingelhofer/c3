import CryptoKit
import Foundation
import TetherCore

// tether-cli: a headless Otoni client for testing the Mac host over the LAN or the Cloudflare tunnel.
// It speaks the same signaling protocol as the iOS app (hello/challenge/auth, then sealed SessionMessages)
// but never starts media: input events and host events travel over the encrypted signaling channel.

let usage = """
usage: tether-cli <command> [options]

commands:
  pair <tether://pair?... url>     pair with a host (stores key + host info in the state file)
  ping [--count N]                 round-trip latency probes (default 5)
  watch [--seconds N]              print every message from the host for N seconds (default 10)
  skydive open|speak|stop          press a Skydive control
  skydive send "<text>" [--no-submit]
  voice <file.pcm> [--realtime] [--rate 16000]
                                   stream 16 kHz mono s16le PCM (1280-byte / 40 ms chunks)
  text "<text>" [--paste] [--submit]
                                   type text into whatever has focus on the Mac
  run                              read commands (one per line) from stdin over ONE connection;
                                   extra script verbs: `wait <seconds>`, `# comment`

options:
  --route lan|tunnel|<host[:port]>|<ws(s)://… or https://… url>   (default: lan)
  --state <path>                   state file (default ~/.tether-cli.json)
  --seconds N                      how long to keep listening after a command (default varies)
  --name <device name>             device name sent in hello (pair only; default "tether-cli")
  --quiet                          don't print pongs / timing lines
"""

// MARK: - Output

let t0 = DispatchTime.now()
func elapsedMs(since t: DispatchTime = t0) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1e6
}

func log(_ s: String) {
    let line = String(format: "[%8.1f ms] ", elapsedMs()) + s + "\n"
    FileHandle.standardOutput.write(Data(line.utf8))
}

func fail(_ s: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("error: \(s)\n".utf8))
    exit(code)
}

func describe(_ s: SkydiveState) -> String {
    "SkydiveState installed=\(s.installed) running=\(s.running) launcherVisible=\(s.launcherVisible) input=\(s.input.debugDescription) buttons=\(s.buttons) lines=\(s.lines)"
}

func describe(_ m: SessionMessage) -> String {
    switch m {
    case .hostInfo(let h):
        let displays = h.displays.map { "\($0.name) \($0.widthPoints)x\($0.heightPoints)\($0.isMain ? " main" : "")" }
        return "hostInfo name=\(h.hostName.debugDescription) chatGPTInstalled=\(h.chatGPTInstalled) screenRecording=\(h.permissions.screenRecording) accessibility=\(h.permissions.accessibility) displays=\(displays)"
    case .hostEvent(let e):
        switch e {
        case .pong(let t): return "hostEvent.pong sentAt=\(t)"
        case .cursor(let x, let y): return String(format: "hostEvent.cursor x=%.3f y=%.3f", x, y)
        case .notice(let n): return "hostEvent.notice \(n.debugDescription)"
        case .skydive(let s): return "hostEvent.skydive " + describe(s)
        case .voice(let v): return "hostEvent.voice VoiceStatus available=\(v.available) active=\(v.active) message=\(v.message.debugDescription)"
        @unknown default: return "hostEvent \(e)"
        }
    case .bye(let r): return "bye reason=\(r.debugDescription)"
    case .frame(let f): return "frame \(f.width)x\(f.height) jpeg=\(f.jpeg.count)B"
    case .offer: return "offer (sdp)"
    case .answer: return "answer (sdp)"
    case .ice: return "ice candidate"
    default: return "\(m)" // startStream/startGlance/frameAck/input, and cases added later (e.g. relayAccess)
    }
}

// MARK: - State file

struct CLIState: Codable {
    var deviceId: String
    var deviceName: String
    var clientPrivateKey: String // base64url raw X25519
    var hostId: String
    var hostName: String
    var hostPublicKey: String // base64url
    var port: UInt16
    var addresses: [String]
    var tunnelURL: String?
    var pairedAt: Date
    var pairedVia: String

    static func load(_ path: String) -> CLIState {
        guard let data = FileManager.default.contents(atPath: path) else {
            fail("no state at \(path); run `tether-cli pair <url>` first")
        }
        do {
            let d = JSONDecoder()
            d.dateDecodingStrategy = .iso8601
            return try d.decode(CLIState.self, from: data)
        } catch { fail("unreadable state \(path): \(error)") }
    }

    func save(_ path: String) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        try e.encode(self).write(to: URL(fileURLWithPath: path), options: .atomic)
        chmod(path, 0o600)
    }

    var privateKey: Curve25519.KeyAgreement.PrivateKey {
        guard let raw = Data(base64URLEncoded: clientPrivateKey),
              let k = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw)
        else { fail("bad client key in state file") }
        return k
    }

    var hostKey: Data {
        guard let k = Data(base64URLEncoded: hostPublicKey) else { fail("bad host key in state file") }
        return k
    }
}

// MARK: - Routes

enum Route {
    case hostPort(String, UInt16)
    case url(URL)

    var label: String {
        switch self {
        case .hostPort(let h, let p): return "ws://\(h.contains(":") ? "[\(h)]" : h):\(p)/"
        case .url(let u): return u.absoluteString
        }
    }

    /// `lan` picks the first non-loopback address in the invite (127.0.0.1 is listed first by the debug invite).
    static func resolve(_ spec: String, addresses: [String], port: UInt16, tunnelURL: String?) -> Route {
        switch spec {
        case "lan":
            let isLoopback = { (a: String) in a == "127.0.0.1" || a == "::1" || a == "localhost" }
            let ipv4 = addresses.first { !isLoopback($0) && $0.split(separator: ".").count == 4 && $0.allSatisfy { $0.isNumber || $0 == "." } }
            guard let a = ipv4 ?? addresses.first(where: { !isLoopback($0) }) ?? addresses.first else {
                fail("invite has no LAN address; pass --route <host[:port]>")
            }
            return .hostPort(a, port)
        case "tunnel":
            guard let t = tunnelURL, var c = URLComponents(string: t) else {
                fail("invite has no tunnel (u=) URL; pass --route wss://… or re-pair with a newer invite")
            }
            c.scheme = (c.scheme == "http" || c.scheme == "ws") ? "ws" : "wss"
            if c.path.isEmpty { c.path = "/" }
            return .url(c.url!)
        default:
            if spec.contains("://") {
                guard let u = URL(string: spec) else { fail("bad route URL \(spec)") }
                return .url(u)
            }
            // host[:port], with [v6]:port support.
            if spec.hasPrefix("["), let close = spec.firstIndex(of: "]") {
                let host = String(spec[spec.index(after: spec.startIndex)..<close])
                let rest = spec[spec.index(after: close)...]
                let p = rest.hasPrefix(":") ? UInt16(rest.dropFirst()) ?? port : port
                return .hostPort(host, p)
            }
            let parts = spec.split(separator: ":")
            if parts.count == 2, let p = UInt16(parts[1]) { return .hostPort(String(parts[0]), p) }
            return .hostPort(spec, port)
        }
    }
}

// MARK: - Connection

/// One authenticated signaling connection. All mutable state lives on `queue`.
final class Connection: @unchecked Sendable {
    let queue = DispatchQueue(label: "tether-cli")
    private let channel: WebSocketChannel
    private let handshake: ClientHandshake
    private var secure: SecureChannel?
    private var tStart = DispatchTime.now()
    private var tReady: DispatchTime?
    private var pendingPings: [Double: DispatchTime] = [:]

    var quiet = false
    var onSession: ((SessionMessage) -> Void)?
    var onClosed: ((String?) -> Void)?
    private(set) var rtts: [Double] = []
    private(set) var latestSkydive: SkydiveState?
    private(set) var latestVoice: VoiceStatus?
    private(set) var hostInfo: HostInfo?
    private(set) var connectMs: Double?
    private(set) var handshakeMs: Double?

    init(route: Route, handshake: ClientHandshake) {
        self.handshake = handshake
        switch route {
        case .hostPort(let h, let p): channel = WebSocketChannel(host: h, port: p, queue: queue)
        case .url(let u): channel = WebSocketChannel(url: u, queue: queue)
        }
    }

    /// Connects and runs the handshake. Returns nil on success, or an error string.
    func open(timeout: Double = 20) -> String? {
        let done = DispatchSemaphore(value: 0)
        var result: String?? = .none // .none = pending
        let finish: (String?) -> Void = { r in
            if case .none = result { result = .some(r); done.signal() }
        }
        queue.sync {
            channel.onState = { [unowned self] state in
                switch state {
                case .connecting:
                    break
                case .ready:
                    self.tReady = .now()
                    self.connectMs = elapsedMs(since: self.tStart)
                    if !self.quiet { log(String(format: "connected (TCP+%@WebSocket) in %.1f ms", self.isTLS ? "TLS+" : "", self.connectMs!)) }
                    self.channel.send(self.handshake.hello())
                case .closed(let reason):
                    finish("connection closed during setup: \(reason ?? "closed")")
                    self.onClosed?(reason)
                }
            }
            channel.onMessage = { [unowned self] msg in
                if self.secure == nil {
                    for step in self.handshake.handle(msg) {
                        switch step {
                        case .send(let m):
                            self.channel.send(m)
                        case .fail(let r):
                            finish("rejected: \(r.reason.rawValue)\(r.message.map { " (\($0))" } ?? "")")
                            self.channel.close()
                        case .established(_, let name, let ch):
                            self.secure = ch
                            self.handshakeMs = elapsedMs(since: self.tReady ?? self.tStart)
                            if !self.quiet { log(String(format: "handshake with %@ done in %.1f ms (total %.1f ms)", name.debugDescription, self.handshakeMs!, elapsedMs(since: self.tStart))) }
                            finish(nil)
                        }
                    }
                    return
                }
                guard case .sealed(let s) = msg, var sec = self.secure else {
                    log("unexpected cleartext after handshake: \(msg)")
                    return
                }
                do {
                    let m = try sec.open(s)
                    self.secure = sec
                    self.received(m)
                } catch {
                    log("failed to open sealed message seq=\(s.seq): \(error)")
                }
            }
            tStart = .now()
            channel.start()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            close()
            return "timed out after \(Int(timeout)) s"
        }
        return queue.sync { result! }
    }

    private var isTLS: Bool {
        if case .url(let u) = channel.connection.endpoint, u.scheme == "wss" { return true }
        return false
    }

    private func received(_ m: SessionMessage) {
        switch m {
        case .hostEvent(.pong(let sentAt)):
            if let t = pendingPings.removeValue(forKey: sentAt) {
                let rtt = elapsedMs(since: t)
                rtts.append(rtt)
                if !quiet { log(String(format: "pong rtt=%.1f ms", rtt)) }
            } else {
                log(describe(m))
            }
        case .hostEvent(.skydive(let s)):
            latestSkydive = s
            log(describe(m))
        case .hostEvent(.voice(let v)):
            latestVoice = v
            log(describe(m))
        case .hostInfo(let h):
            hostInfo = h
            log(describe(m))
        default:
            log(describe(m))
        }
        onSession?(m)
    }

    func send(_ m: SessionMessage) {
        queue.async { [self] in
            guard var s = secure, let wire = try? s.seal(m) else { return }
            secure = s
            channel.send(wire)
        }
    }

    func input(_ e: InputEvent) { send(.input(e)) }

    func ping() {
        queue.async { [self] in
            let sentAt = Date().timeIntervalSince1970
            pendingPings[sentAt] = .now()
            guard var s = secure, let wire = try? s.seal(.input(.ping(sentAt: sentAt))) else { return }
            secure = s
            channel.send(wire)
        }
    }

    func snapshot<T>(_ body: (Connection) -> T) -> T { queue.sync { body(self) } }

    func close(bye: Bool = false) {
        queue.sync { onClosed = nil } // we're closing on purpose; don't report it as an error
        if bye {
            send(.bye(reason: "tether-cli done"))
            Thread.sleep(forTimeInterval: 0.25)
        }
        queue.sync { channel.close() }
    }
}

// MARK: - Argument parsing

struct Args {
    var positional: [String] = []
    var flags: [String: String] = [:]
    var switches: Set<String> = []

    static let valued: Set<String> = ["--route", "--state", "--seconds", "--count", "--name", "--rate"]

    init(_ argv: [String]) {
        var i = 0
        while i < argv.count {
            let a = argv[i]
            if Self.valued.contains(a) {
                guard i + 1 < argv.count else { fail("\(a) needs a value") }
                flags[a] = argv[i + 1]
                i += 2
            } else if a.hasPrefix("--") && a.count > 2 {
                switches.insert(a)
                i += 1
            } else {
                positional.append(a)
                i += 1
            }
        }
    }

    func double(_ k: String) -> Double? { flags[k].flatMap(Double.init) }
}

// MARK: - Commands

func connect(_ state: CLIState, routeSpec: String, pairing: ClientHandshake.Pairing? = nil, quiet: Bool) -> Connection {
    let route = Route.resolve(routeSpec, addresses: state.addresses, port: state.port, tunnelURL: state.tunnelURL)
    if !quiet { log("route \(routeSpec) -> \(route.label)\(pairing != nil ? " (pairing)" : "")") }
    let hs = ClientHandshake(deviceId: state.deviceId, deviceName: state.deviceName, privateKey: state.privateKey,
                             hostId: state.hostId, hostPublicKey: state.hostKey, pairing: pairing)
    let c = Connection(route: route, handshake: hs)
    c.quiet = quiet
    c.onClosed = { reason in log("connection closed: \(reason ?? "by peer")") }
    if let err = c.open() { fail(err, code: 2) }
    return c
}

func listen(_ seconds: Double) {
    if seconds > 0 { Thread.sleep(forTimeInterval: seconds) }
}

func doPing(_ c: Connection, count: Int, quiet: Bool) {
    let before = c.snapshot { $0.rtts.count }
    for i in 0..<count {
        c.ping()
        if i < count - 1 { Thread.sleep(forTimeInterval: 0.25) }
    }
    // Wait for the last pong (up to 5 s).
    let deadline = Date().addingTimeInterval(5)
    while c.snapshot({ $0.rtts.count }) - before < count, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
    let rtts = Array(c.snapshot { $0.rtts }.dropFirst(before))
    if rtts.isEmpty { log("ping: no pongs received"); return }
    let avg = rtts.reduce(0, +) / Double(rtts.count)
    log(String(format: "ping: %d/%d pongs, rtt min/avg/max = %.1f/%.1f/%.1f ms", rtts.count, count, rtts.min()!, avg, rtts.max()!))
}

func doVoice(_ c: Connection, path: String, realtime: Bool, rate: Int) {
    guard let pcm = FileManager.default.contents(atPath: path) else { fail("can't read \(path)") }
    let chunk = 1280 // 40 ms at 16 kHz mono s16le
    let chunkDur = Double(chunk / 2) / Double(rate)
    let chunks = (pcm.count + chunk - 1) / chunk
    log(String(format: "voice: begin(sampleRate: %d), %d bytes = %.2f s, %d chunks%@", rate, pcm.count, Double(pcm.count / 2) / Double(rate), chunks, realtime ? ", realtime pacing" : ""))
    c.input(.voice(.begin(sampleRate: rate)))
    let start = DispatchTime.now()
    var seq = 0
    for off in stride(from: 0, to: pcm.count, by: chunk) {
        seq += 1
        c.input(.voice(.chunk(seq: seq, pcm: pcm.subdata(in: off..<min(off + chunk, pcm.count)))))
        if realtime {
            // Absolute schedule so pacing doesn't drift.
            let target = start + .nanoseconds(Int(Double(seq) * chunkDur * 1e9))
            let now = DispatchTime.now()
            if target > now { Thread.sleep(forTimeInterval: Double(target.uptimeNanoseconds - now.uptimeNanoseconds) / 1e9) }
        }
    }
    c.input(.voice(.end))
    log(String(format: "voice: sent %d chunks + end in %.1f ms", seq, elapsedMs(since: start)))
}

/// Runs one command on an open connection. Returns false for an unknown command.
@discardableResult
func perform(_ args: Args, on c: Connection, quiet: Bool) -> Bool {
    let p = args.positional
    guard let cmd = p.first else { return false }
    switch cmd {
    case "ping":
        doPing(c, count: Int(args.flags["--count"] ?? "") ?? 5, quiet: quiet)
        listen(args.double("--seconds") ?? 0)
    case "watch":
        let s = args.double("--seconds") ?? (p.count > 1 ? Double(p[1]) : nil) ?? 10
        log("watching for \(s) s")
        listen(s)
    case "wait", "sleep":
        listen(p.count > 1 ? Double(p[1]) ?? 1 : 1)
    case "skydive":
        guard p.count >= 2 else { fail("skydive open|speak|stop|send \"text\"") }
        let command: SkydiveCommand
        switch p[1] {
        case "open": command = .open
        case "speak": command = .speak
        case "stop": command = .stop
        case "send":
            guard p.count >= 3 else { fail("skydive send \"<text>\"") }
            command = .send(text: p[2...].joined(separator: " "), submit: !args.switches.contains("--no-submit"))
        default: fail("unknown skydive command \(p[1])")
        }
        log("send skydive(\(command))")
        c.input(.skydive(command))
        listen(args.double("--seconds") ?? 3)
    case "voice":
        guard p.count >= 2 else { fail("voice <file.pcm> [--realtime]") }
        doVoice(c, path: p[1], realtime: args.switches.contains("--realtime"), rate: Int(args.flags["--rate"] ?? "") ?? 16_000)
        listen(args.double("--seconds") ?? 3)
    case "text":
        guard p.count >= 2 else { fail("text \"<text>\"") }
        let text = p[1...].joined(separator: " ")
        let method: TextMethod = args.switches.contains("--paste") ? .paste : .type
        log("send text(\(text.debugDescription), method: \(method), submit: \(args.switches.contains("--submit")))")
        c.input(.text(text, method: method, submit: args.switches.contains("--submit")))
        listen(args.double("--seconds") ?? 1)
    default:
        return false
    }
    return true
}

/// Minimal shell-like splitting for `run` scripts: whitespace, "double" and 'single' quotes.
func splitLine(_ line: String) -> [String] {
    var out: [String] = [], cur = "", quote: Character?, any = false
    for ch in line {
        if let q = quote {
            if ch == q { quote = nil } else { cur.append(ch) }
        } else if ch == "\"" || ch == "'" {
            quote = ch; any = true
        } else if ch == " " || ch == "\t" {
            if any || !cur.isEmpty { out.append(cur); cur = ""; any = false }
        } else {
            cur.append(ch)
        }
    }
    if any || !cur.isEmpty { out.append(cur) }
    return out
}

func printSummary(_ c: Connection) {
    c.snapshot { c in
        var parts: [String] = []
        if let v = c.connectMs { parts.append(String(format: "connect=%.1fms", v)) }
        if let v = c.handshakeMs { parts.append(String(format: "handshake=%.1fms", v)) }
        if !c.rtts.isEmpty { parts.append(String(format: "rtt(avg)=%.1fms", c.rtts.reduce(0, +) / Double(c.rtts.count))) }
        if let s = c.latestSkydive { parts.append("skydive.launcherVisible=\(s.launcherVisible) running=\(s.running) lines=\(s.lines.count)") }
        if let v = c.latestVoice { parts.append("voice.active=\(v.active)") }
        log("summary: " + parts.joined(separator: " "))
    }
}

// MARK: - Entry point

@main
struct TetherCLI {
    static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let argv = Array(CommandLine.arguments.dropFirst())
        if argv.isEmpty || argv.contains("-h") || argv.contains("--help") {
            print(usage)
            exit(argv.isEmpty ? 64 : 0)
        }
        let args = Args(argv)
        let statePath = (args.flags["--state"] ?? "~/.tether-cli.json").expandingTildeInPath
        let routeSpec = args.flags["--route"] ?? "lan"
        let quiet = args.switches.contains("--quiet")
        guard let cmd = args.positional.first else { fail(usage, code: 64) }

        switch cmd {
        case "pair":
            guard args.positional.count >= 2, let url = URL(string: args.positional[1]),
                  let invite = PairingInvite(url: url)
            else { fail("pair needs a valid tether://pair?… URL") }
            let key = Curve25519.KeyAgreement.PrivateKey()
            let state = CLIState(
                deviceId: "cli-" + UUID().uuidString.lowercased(),
                deviceName: args.flags["--name"] ?? "tether-cli",
                clientPrivateKey: key.rawRepresentation.base64URLEncoded,
                hostId: invite.hostId, hostName: invite.hostName,
                hostPublicKey: invite.hostPublicKey.base64URLEncoded,
                port: invite.port, addresses: invite.addresses, tunnelURL: invite.tunnelURL,
                pairedAt: Date(), pairedVia: routeSpec
            )
            log("invite: host=\(invite.hostName.debugDescription) id=\(invite.hostId) port=\(invite.port) addresses=\(invite.addresses) tunnel=\(invite.tunnelURL ?? "none")")
            let c = connect(state, routeSpec: routeSpec, pairing: .init(inviteId: invite.inviteId, token: invite.token), quiet: quiet)
            do { try state.save(statePath) } catch { fail("paired, but couldn't write \(statePath): \(error)") }
            log("paired as \(state.deviceId); state saved to \(statePath)")
            listen(args.double("--seconds") ?? 2)
            printSummary(c)
            c.close(bye: true)

        case "run":
            let state = CLIState.load(statePath)
            let c = connect(state, routeSpec: routeSpec, quiet: quiet)
            while let line = readLine() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                log("> \(trimmed)")
                let sub = Args(splitLine(trimmed))
                if !perform(sub, on: c, quiet: quiet) { log("unknown script command: \(trimmed)") }
            }
            printSummary(c)
            c.close(bye: true)

        case "ping", "watch", "skydive", "voice", "text":
            let state = CLIState.load(statePath)
            let c = connect(state, routeSpec: routeSpec, quiet: quiet)
            perform(args, on: c, quiet: quiet)
            printSummary(c)
            c.close(bye: true)

        default:
            fail("unknown command \(cmd)\n\n\(usage)", code: 64)
        }
        Thread.sleep(forTimeInterval: 0.1)
        exit(0)
    }
}

extension String {
    var expandingTildeInPath: String { (self as NSString).expandingTildeInPath }
}
