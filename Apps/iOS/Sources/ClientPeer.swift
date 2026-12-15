import Foundation
import TetherCore
import TetherRTC
@preconcurrency import WebRTC

/// Receiving side of the WebRTC session. Answers the host's offer.
final class ClientPeer: NSObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    private let pc: RTCPeerConnection
    private var control: RTCDataChannel?
    private var closed = false

    // All callbacks are delivered on the main queue.
    var onSignal: ((SessionMessage) -> Void)?
    var onVideoTrack: ((RTCVideoTrack) -> Void)?
    var onState: ((RTCPeerConnectionState) -> Void)?
    var onControlOpen: (() -> Void)?
    var onHostEvent: ((HostEvent) -> Void)?

    override init() {
        pc = RTCSupport.factory.peerConnection(with: RTCSupport.configuration(), constraints: RTCSupport.emptyConstraints, delegate: nil)!
        super.init()
        pc.delegate = self
    }

    func handleOffer(_ offer: SessionDescription) async throws {
        try await pc.setRemoteDescription(offer.rtc)
        let answer = try await withCheckedThrowingContinuation { (c: CheckedContinuation<RTCSessionDescription, Error>) in
            pc.answer(for: RTCSupport.emptyConstraints) { sdp, err in
                if let sdp { c.resume(returning: sdp) } else { c.resume(throwing: err ?? NSError(domain: "Otoni", code: 3)) }
            }
        }
        try await pc.setLocalDescription(answer)
        await MainActor.run { onSignal?(.answer(SessionDescription(answer))) }
    }

    func addCandidate(_ c: IceCandidate) {
        pc.add(c.rtc) { _ in }
    }

    func send(_ event: InputEvent) {
        control?.sendJSON(event)
    }

    var isControlOpen: Bool { control?.readyState == .open }

    func close() {
        guard !closed else { return }
        closed = true
        control?.close()
        pc.close()
    }

    // MARK: RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        guard let track = rtpReceiver.track as? RTCVideoTrack else { return }
        DispatchQueue.main.async { self.onVideoTrack?(track) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        guard dataChannel.label == TetherConstants.controlChannelLabel else { return }
        control = dataChannel
        dataChannel.delegate = self
        if dataChannel.readyState == .open { DispatchQueue.main.async { self.onControlOpen?() } }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let c = IceCandidate(candidate)
        DispatchQueue.main.async { self.onSignal?(.ice(c)) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        DispatchQueue.main.async { self.onState?(newState) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    // MARK: RTCDataChannelDelegate

    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        if dataChannel.readyState == .open { DispatchQueue.main.async { self.onControlOpen?() } }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard let e = try? TetherCoding.decode(HostEvent.self, from: buffer.data) else { return }
        DispatchQueue.main.async { self.onHostEvent?(e) }
    }
}
