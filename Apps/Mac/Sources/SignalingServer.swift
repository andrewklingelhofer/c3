import Foundation
import Network
import TetherCore

/// Accepts WebSocket connections on the LAN / tailnet and advertises the host over Bonjour.
/// The Bonjour service name is the host ID, so paired phones can find it without browsing.
final class SignalingServer {
    private var listener: NWListener?
    private let port: UInt16
    private let serviceName: String
    var onConnection: ((WebSocketChannel) -> Void)?
    var onState: ((String) -> Void)?

    /// Failed handshakes per remote IP, to slow down guessing.
    private var failures: [String: [Date]] = [:]

    init(port: UInt16 = TetherConstants.defaultPort, serviceName: String) {
        self.port = port
        self.serviceName = serviceName
    }

    func start() {
        do {
            let l = try NWListener(using: WebSocketChannel.parameters(), on: NWEndpoint.Port(rawValue: port)!)
            l.service = NWListener.Service(name: serviceName, type: TetherConstants.bonjourServiceType)
            l.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready: self?.onState?("Listening on port \(self?.port ?? 0)")
                case .failed(let e): self?.onState?("Listener failed: \(e.localizedDescription)")
                case .waiting(let e): self?.onState?("Waiting: \(e.localizedDescription)")
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                guard let self else { return conn.cancel() }
                if self.isRateLimited(conn.endpoint) {
                    conn.cancel()
                    return
                }
                self.onConnection?(WebSocketChannel(accepted: conn, queue: .main))
            }
            l.start(queue: .main)
            listener = l
        } catch {
            onState?("Could not listen on port \(port): \(error.localizedDescription)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    func recordFailure(key: String) {
        failures[key, default: []].append(Date())
    }

    private func isRateLimited(_ endpoint: NWEndpoint) -> Bool {
        let key = Self.ip(endpoint)
        // Everything through the Cloudflare tunnel arrives from loopback. Don't let strangers lock the
        // owner out; brute force is infeasible anyway (X25519 keys + 256-bit one-time tokens).
        if key.contains("127.0.0.1") || key == "::1" { return false }
        let recent = (failures[key] ?? []).filter { $0 > Date().addingTimeInterval(-300) }
        failures[key] = recent
        return recent.count >= 10
    }

    private static func ip(_ e: NWEndpoint) -> String {
        if case .hostPort(let host, _) = e { return "\(host)" }
        return "\(e)"
    }
}
