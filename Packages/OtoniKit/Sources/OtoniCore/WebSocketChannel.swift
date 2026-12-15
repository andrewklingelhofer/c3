import Foundation
import Network

/// A JSON `WireMessage` channel over a WebSocket, built on Network.framework so the same
/// type works for the host (accepted connections) and the client (outgoing connections).
/// All callbacks are delivered on `queue`.
public final class WebSocketChannel: @unchecked Sendable {
    public enum State: Equatable { case connecting, ready, closed(String?) }

    public let connection: NWConnection
    public let queue: DispatchQueue
    public var onState: ((State) -> Void)?
    public var onMessage: ((WireMessage) -> Void)?
    private var closed = false

    /// Wrap a connection accepted by an `NWListener`.
    public init(accepted connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    /// Open a client connection to `ws://host:port/`.
    public convenience init(host: String, port: UInt16, queue: DispatchQueue, timeout: Int = 6) {
        let urlHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host // IPv6 literal
        let url = URL(string: "ws://\(urlHost):\(port)/")!
        self.init(accepted: NWConnection(to: .url(url), using: Self.parameters(connectTimeout: timeout)), queue: queue)
    }

    /// Open a client connection to a Bonjour-advertised host (service name = host ID).
    public convenience init(bonjourServiceName name: String, queue: DispatchQueue, timeout: Int = 6) {
        let endpoint = NWEndpoint.service(name: name, type: OtoniConstants.bonjourServiceType, domain: "local.", interface: nil)
        self.init(accepted: NWConnection(to: endpoint, using: Self.parameters(connectTimeout: timeout)), queue: queue)
    }

    /// Open a client connection to a full `ws://` or `wss://` URL (e.g. a Cloudflare quick tunnel).
    public convenience init(url: URL, queue: DispatchQueue, timeout: Int = 10, relayTicket: String? = nil) {
        let tls = url.scheme == "wss" || url.scheme == "https"
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        c.scheme = tls ? "wss" : "ws"
        if c.path.isEmpty { c.path = "/" }
        self.init(accepted: NWConnection(to: .url(c.url!), using: Self.parameters(connectTimeout: timeout, tls: tls, relayTicket: relayTicket)), queue: queue)
    }

    public static func parameters(connectTimeout: Int = 6, tls: Bool = false, relayTicket: String? = nil) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = connectTimeout
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let params = NWParameters(tls: tls ? NWProtocolTLS.Options() : nil, tcp: tcp)
        let ws = NWProtocolWebSocket.Options()
        // Keep the 30-day admission ticket out of URLs and access logs.
        if let relayTicket {
            ws.setAdditionalHeaders([(name: "Authorization", value: "Ticket \(relayTicket)")])
        }
        ws.autoReplyPing = true
        ws.maximumMessageSize = 8 << 20 // glance frames
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        params.includePeerToPeer = true
        return params
    }

    public func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.onState?(.ready)
                self.receive()
            case .failed(let e):
                self.finish(e.localizedDescription)
            case .waiting(let e):
                // Unreachable for now (e.g. no route). Treat as failure so the client can try the next address.
                self.finish(e.localizedDescription)
            case .cancelled:
                self.finish(nil)
            default:
                break
            }
        }
        onState?(.connecting)
        connection.start(queue: queue)
    }

    public func send(_ message: WireMessage) {
        guard !closed, let data = try? OtoniCoding.encode(message) else { return }
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let ctx = NWConnection.ContentContext(identifier: "wire", metadata: [meta])
        connection.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { [weak self] error in
            if let error { self?.finish(error.localizedDescription) }
        })
    }

    public func close() {
        guard !closed else { return }
        connection.cancel()
    }

    private func receive() {
        connection.receiveMessage { [weak self] content, context, _, error in
            guard let self, !self.closed else { return }
            if let error {
                self.finish(error.localizedDescription)
                return
            }
            let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            if meta?.opcode == .close {
                self.finish(nil)
                return
            }
            if let content, !content.isEmpty {
                if let msg = try? OtoniCoding.decode(WireMessage.self, from: content) {
                    self.onMessage?(msg)
                } else {
                    self.finish("Malformed message")
                    return
                }
            }
            self.receive()
        }
    }

    private func finish(_ reason: String?) {
        guard !closed else { return }
        closed = true
        connection.cancel()
        onState?(.closed(reason))
        onState = nil
        onMessage = nil
    }
}
