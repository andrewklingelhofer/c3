import Foundation
import TetherCore
@preconcurrency import WebRTC

/// Shared WebRTC setup for host and client.
public enum RTCSupport {
    public static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        let enc = RTCDefaultVideoEncoderFactory()
        // Hardware H.264 via VideoToolbox on both ends.
        if let h264 = RTCDefaultVideoEncoderFactory.supportedCodecs().first(where: { $0.name == kRTCVideoCodecH264Name }) {
            enc.preferredCodec = h264
        }
        return RTCPeerConnectionFactory(encoderFactory: enc, decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    /// Free public STUN servers. They only tell each side its public address so the phone and Mac can
    /// punch a direct UDP path through home routers. No media ever flows through them.
    /// LAN and Tailscale paths don't need them (host candidates are directly reachable).
    /// When hole punching fails (some cellular carriers), the app falls back to glance mode over the tunnel.
    public static let freeStunServers = [
        RTCIceServer(urlStrings: ["stun:stun.cloudflare.com:3478", "stun:stun.l.google.com:19302"]),
    ]

    public static func configuration(iceServers: [RTCIceServer] = freeStunServers) -> RTCConfiguration {
        let c = RTCConfiguration()
        c.iceServers = iceServers
        c.sdpSemantics = .unifiedPlan
        c.bundlePolicy = .maxBundle
        c.rtcpMuxPolicy = .require
        c.continualGatheringPolicy = .gatherContinually
        c.tcpCandidatePolicy = .disabled
        // Include VPN interfaces (Tailscale's utun) and loopback for simulator testing.
        c.candidateNetworkPolicy = .all
        return c
    }

    public static var emptyConstraints: RTCMediaConstraints {
        RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    }

    /// Reorders codec preferences so H.264 is negotiated first.
    public static func preferH264(on transceiver: RTCRtpTransceiver) {
        let caps = factory.rtpSenderCapabilities(forKind: kRTCMediaStreamTrackKindVideo).codecs
        let h264 = caps.filter { $0.name == kRTCVideoCodecH264Name }
        let rest = caps.filter { $0.name != kRTCVideoCodecH264Name }
        try? transceiver.setCodecPreferences(h264 + rest, error: ())
    }
}

public extension SessionDescription {
    init(_ d: RTCSessionDescription) {
        let kind: Kind
        switch d.type {
        case .offer: kind = .offer
        case .answer: kind = .answer
        case .prAnswer: kind = .pranswer
        case .rollback: kind = .rollback
        @unknown default: kind = .offer
        }
        self.init(kind: kind, sdp: d.sdp)
    }

    var rtc: RTCSessionDescription {
        let t: RTCSdpType
        switch kind {
        case .offer: t = .offer
        case .answer: t = .answer
        case .pranswer: t = .prAnswer
        case .rollback: t = .rollback
        }
        return RTCSessionDescription(type: t, sdp: sdp)
    }
}

public extension IceCandidate {
    init(_ c: RTCIceCandidate) {
        self.init(sdp: c.sdp, sdpMLineIndex: c.sdpMLineIndex, sdpMid: c.sdpMid)
    }

    var rtc: RTCIceCandidate {
        RTCIceCandidate(sdp: sdp, sdpMLineIndex: sdpMLineIndex, sdpMid: sdpMid)
    }
}

public extension RTCDataChannel {
    @discardableResult
    func sendJSON<T: Encodable>(_ value: T) -> Bool {
        guard readyState == .open, let data = try? TetherCoding.encode(value) else { return false }
        return sendData(RTCDataBuffer(data: data, isBinary: false))
    }
}
