import Foundation
import Network
import OtoniCore

/// Only accept direct peers with private or shared IPv4 addresses.
/// The pairing handshake authenticates the peer before screen sharing.
final class SignalingServer {
    private var listener: NWListener?
    private let port = OtoniConstants.defaultPort
    var onConnection: ((WebSocketChannel) -> Void)?
    var onState: ((String) -> Void)?

    /// Failed handshakes per remote IP, to slow down guessing.
    private var failures: [String: [Date]] = [:]

    func start() {
        do {
            let l = try NWListener(using: WebSocketChannel.parameters(), on: NWEndpoint.Port(rawValue: port)!)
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
                guard let ip = Self.peerAddress(conn.endpoint), DirectRoute(ip) != nil, !self.isRateLimited(ip) else {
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

    private func isRateLimited(_ key: String) -> Bool {
        let recent = (failures[key] ?? []).filter { $0 > Date().addingTimeInterval(-300) }
        failures[key] = recent.isEmpty ? nil : recent
        return recent.count >= 10
    }

    static func peerAddress(_ endpoint: NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let ip):
            return ip.rawValue.map { String($0) }.joined(separator: ".")
        case .ipv6(let ip):
            // Network.framework can represent an IPv4 peer as ::ffff:a.b.c.d.
            let bytes = ip.rawValue
            guard bytes.prefix(12) == Data(repeating: 0, count: 10) + Data([255, 255]) else { return nil }
            return bytes.suffix(4).map { String($0) }.joined(separator: ".")
        default: return nil
        }
    }
}

extension WebSocketChannel {
    var peerKey: String { SignalingServer.peerAddress(connection.endpoint) ?? "unknown" }
}
