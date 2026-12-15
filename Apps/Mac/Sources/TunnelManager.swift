import AppKit
import Foundation
import TetherCore

/// Runs a free Cloudflare "quick tunnel" (`cloudflared tunnel --url …`): no Cloudflare account,
/// no domain, no port forwarding. It gives the Mac a public `https://<random>.trycloudflare.com`
/// address that forwards to the local signaling WebSocket.
///
/// Only signaling, voice-as-text, key presses and (as a fallback) low-rate glance frames go through
/// it. Live video goes peer-to-peer over WebRTC whenever possible, because Cloudflare's terms don't
/// allow streaming video through their network on the free plan.
///
/// The URL changes every time the tunnel restarts; the Mac republishes it to iCloud so the phone
/// always knows the current one.
@MainActor
final class TunnelManager: ObservableObject {
    enum State: Equatable {
        case off
        case needsCloudflared
        case installing
        case starting
        case running(URL)
        case failed(String)
    }

    @Published private(set) var state: State = .off
    /// Off unless explicitly turned on: the relay replaced quick tunnels. (The old "remoteAccess" setting is
    /// ignored on purpose, so Macs that had it on stop opening public tunnels nobody uses.)
    @Published var enabled: Bool = UserDefaults.standard.bool(forKey: "quickTunnel") || ProcessInfo.processInfo.environment["TETHER_QUICK_TUNNEL"] != nil {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "quickTunnel")
            enabled ? start() : stop()
        }
    }

    var url: URL? {
        if case .running(let u) = state { return u }
        return nil
    }

    var onURLChange: ((URL?) -> Void)?

    private let localPort: UInt16
    private var process: Process?
    private var restartAttempts = 0
    /// Cloudflare refused to create a quick tunnel (too many created recently from this IP).
    private var rateLimited = false
    private var stopping = false

    init(localPort: UInt16) {
        self.localPort = localPort
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.process?.terminate() }
        }
        killOrphan()
    }

    func start() {
        guard enabled, process == nil else { return }
        guard let binary = Self.binaryPath() else {
            state = .needsCloudflared
            return
        }
        stopping = false
        state = .starting

        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        p.arguments = ["tunnel", "--no-autoupdate", "--url", "http://127.0.0.1:\(localPort)"]
        let pipe = Pipe()
        p.standardError = pipe
        p.standardOutput = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let text = String(decoding: h.availableData, as: UTF8.self)
            if text.contains("status 429") {
                Task { @MainActor in self?.rateLimited = true }
            }
            guard let r = text.range(of: #"https://[a-z0-9-]+\.trycloudflare\.com"#, options: .regularExpression),
                  let url = URL(string: String(text[r])) else { return }
            Task { @MainActor in
                guard let self else { return }
                self.restartAttempts = 0
                self.state = .running(url)
                self.onURLChange?(url)
            }
        }
        p.terminationHandler = { [weak self] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor in self?.processExited(proc) }
        }
        do {
            try p.run()
            process = p
            UserDefaults.standard.set(Int(p.processIdentifier), forKey: "cloudflaredPID")
        } catch {
            state = .failed("Couldn't start cloudflared: \(error.localizedDescription)")
        }
    }

    func stop() {
        stopping = true
        process?.terminate()
        process = nil
        state = .off
        onURLChange?(nil)
    }

    /// Downloads the official cloudflared binary from GitHub into Application Support.
    func installCloudflared() {
        state = .installing
        Task {
            do {
                let arch = ProcessInfo.processInfo.machineHardwareName.contains("arm") ? "arm64" : "amd64"
                let src = URL(string: "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-darwin-\(arch).tgz")!
                let (tmp, response) = try await URLSession.shared.download(from: src)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let dir = Self.supportBinDir
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let tar = Process()
                tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                tar.arguments = ["-xzf", tmp.path, "-C", dir.path]
                try tar.run()
                tar.waitUntilExit()
                guard tar.terminationStatus == 0, Self.binaryPath() != nil else { throw URLError(.cannotDecodeContentData) }
                state = .off
                start()
            } catch {
                state = .failed("Couldn't download cloudflared. Install it with `brew install cloudflared`.")
            }
        }
    }

    private func processExited(_ proc: Process) {
        guard proc === process else { return } // an older tunnel we already replaced or stopped
        let status = proc.terminationStatus
        process = nil
        onURLChange?(nil)
        guard enabled, !stopping else {
            state = .off
            return
        }
        restartAttempts += 1
        var delay = min(60.0, pow(2.0, Double(restartAttempts)))
        if rateLimited {
            // Quick tunnels are rate limited per IP; hammering makes it worse. Wait it out.
            rateLimited = false
            delay = 15 * 60
            state = .failed("Cloudflare is rate-limiting new quick tunnels. Retrying in 15 min (the relay keeps working).")
        } else {
            state = .failed("Tunnel stopped (exit \(status)). Retrying in \(Int(delay))s…")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.start() }
    }

    /// If the app crashed last time, its cloudflared child may still be running.
    /// Only kill a cloudflared left behind by a crashed Otoni: one whose parent is gone (reparented to launchd).
    /// A tunnel owned by another running Otoni instance is left alone.
    /// Matches every quick tunnel to this port (any number of earlier crashed copies), not just the last PID.
    private func killOrphan() {
        let needle = "--url http://127.0.0.1:\(localPort)"
        DispatchQueue.global(qos: .utility).async {
            let ps = Process()
            ps.executableURL = URL(fileURLWithPath: "/bin/ps")
            ps.arguments = ["-axo", "pid=,ppid=,command="]
            let out = Pipe()
            ps.standardOutput = out
            guard (try? ps.run()) != nil else { return }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            ps.waitUntilExit()
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
                guard parts.count == 3, let pid = pid_t(parts[0]), parts[1] == "1",
                      parts[2].contains("cloudflared tunnel"), parts[2].hasSuffix(needle) else { continue }
                NSLog("Otoni: stopping leftover tunnel \(pid)")
                kill(pid, SIGTERM)
            }
        }
    }

    static var supportBinDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Otoni/bin", isDirectory: true)
    }

    static func binaryPath() -> String? {
        [supportBinDir.appendingPathComponent("cloudflared").path, "/opt/homebrew/bin/cloudflared", "/usr/local/bin/cloudflared"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

private extension ProcessInfo {
    var machineHardwareName: String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
