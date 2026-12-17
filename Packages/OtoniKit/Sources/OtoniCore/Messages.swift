import Foundation

// MARK: - Signaling wire format
//
// Every WebSocket text frame on the signaling connection is one JSON-encoded `WireMessage`.
// Only the handshake travels in the clear. After `auth` succeeds, everything is a `sealed`
// message whose payload is a ChaCha20-Poly1305 encrypted `SessionMessage` (see `SecureChannel`).
//
//   client                                   host
//     | -- hello(deviceId, nonce, pairing?) -> |   pairing present => verify one-time token
//     | <- challenge(hostId, nonce, proof) --- |   proof = HMAC(K, "host" | cN | hN)
//     | -- auth(proof) ----------------------> |   proof = HMAC(K, "client" | cN | hN)
//     | <======== sealed(SessionMessage) =====> |   screen / input / bye
//
// K is the long-term per-device key derived from X25519(hostKey, deviceKey). It never crosses the wire.

public enum WireMessage: Codable, Equatable, Sendable {
    case hello(Hello)
    case challenge(Challenge)
    case auth(Auth)
    case rejected(Rejected)
    case sealed(Sealed)

    public struct Hello: Codable, Equatable, Sendable {
        public var protocolVersion: Int
        public var deviceId: String
        public var deviceName: String
        public var nonce: Data
        /// Present only the first time a device connects, using a token from a `PairingInvite`.
        public var pairing: PairingRequest?

        public init(protocolVersion: Int = OtoniConstants.protocolVersion, deviceId: String, deviceName: String, nonce: Data, pairing: PairingRequest?) {
            self.protocolVersion = protocolVersion
            self.deviceId = deviceId
            self.deviceName = deviceName
            self.nonce = nonce
            self.pairing = pairing
        }
    }

    public struct PairingRequest: Codable, Equatable, Sendable {
        public var inviteId: String
        public var clientPublicKey: Data
        /// HMAC(inviteToken, clientPublicKey | deviceId)
        public var proof: Data

        public init(inviteId: String, clientPublicKey: Data, proof: Data) {
            self.inviteId = inviteId
            self.clientPublicKey = clientPublicKey
            self.proof = proof
        }
    }

    public struct Challenge: Codable, Equatable, Sendable {
        public var hostId: String
        public var hostName: String
        public var nonce: Data
        public var proof: Data

        public init(hostId: String, hostName: String, nonce: Data, proof: Data) {
            self.hostId = hostId
            self.hostName = hostName
            self.nonce = nonce
            self.proof = proof
        }
    }

    public struct Auth: Codable, Equatable, Sendable {
        public var proof: Data
        public init(proof: Data) { self.proof = proof }
    }

    public struct Rejected: Codable, Equatable, Sendable {
        public enum Reason: String, Codable, Sendable {
            case unpaired, badProof, inviteExpired, versionMismatch, busy, rateLimited, internalError
        }
        public var reason: Reason
        public var message: String?
        public init(reason: Reason, message: String? = nil) {
            self.reason = reason
            self.message = message
        }
    }

    public struct Sealed: Codable, Equatable, Sendable {
        public var seq: UInt64
        public var box: Data
        public init(seq: UInt64, box: Data) {
            self.seq = seq
            self.box = box
        }
    }
}

// MARK: - Session messages (inside `sealed`)

public enum SessionMessage: Codable, Equatable, Sendable {
    /// Host -> client once authenticated: what is being shared.
    case hostInfo(HostInfo)
    case bye(reason: String?)

    // Both H.264 and snapshots travel on the authenticated connection.
    case startGlance(GlanceRequest)
    case frame(GlanceFrame)
    /// H.264 access unit.
    case video(VideoChunk)
    /// Client -> host: start the H.264 socket stream over from a keyframe.
    case requestKeyframe
    case frameAck
    case input(InputEvent)
    case hostEvent(HostEvent)
    /// Client -> host: live microphone audio, played into a virtual input device on the Mac.
    /// Host -> client: the Mac's own sound, after the client asked for it with `hostAudio(true)`.
    case audio(AudioChunk)
    /// Client -> host: start or stop sending the Mac's sound.
    case hostAudio(Bool)
}

/// Live audio in either direction: mono, 16-bit signed PCM, little-endian.
public struct AudioChunk: Codable, Equatable, Sendable {
    public static let sampleRate = 24_000
    public var seq: Int
    public var sampleRate: Int
    public var pcm: Data
    public init(seq: Int, sampleRate: Int = AudioChunk.sampleRate, pcm: Data) {
        self.seq = seq
        self.sampleRate = sampleRate
        self.pcm = pcm
    }

    /// Check a chunk before handing its numbers to the audio engine: a known rate and at most 1 s of samples.
    public var isSupported: Bool {
        [16_000, 24_000, 48_000].contains(sampleRate) && !pcm.isEmpty && pcm.count % 2 == 0 && pcm.count <= sampleRate * 2
    }
}

public struct GlanceRequest: Codable, Equatable, Sendable {
    public enum Codec: String, Codable, Sendable { case jpeg, h264 }
    public var maxLongEdge: Int
    public var maxFramesPerSecond: Double
    public var jpegQuality: Double
    /// A nil display ID selects the main display.
    public var displayId: UInt32?
    public var adaptive: Bool?
    /// Defaults to JPEG.
    public var codec: Codec?
    /// Frames allowed in flight before the host waits for acks (nil = 1).
    public var window: Int?
    /// H.264 target bitrate.
    public var bitrateKbps: Int?
    public init(maxLongEdge: Int = 1600, maxFramesPerSecond: Double = 4, jpegQuality: Double = 0.5,
                codec: Codec? = nil, window: Int? = nil, bitrateKbps: Int? = nil) {
        self.maxLongEdge = maxLongEdge
        self.maxFramesPerSecond = maxFramesPerSecond
        self.jpegQuality = jpegQuality
        self.codec = codec
        self.window = window
        self.bitrateKbps = bitrateKbps
    }

    /// Check the request before passing numeric settings to ScreenCaptureKit and VideoToolbox.
    public var isSupported: Bool {
        (320...2560).contains(maxLongEdge) && (1...60).contains(maxFramesPerSecond)
            && (0...1).contains(jpegQuality) && (1...12).contains(window ?? 1)
            && (1...12_000).contains(bitrateKbps ?? 2500)
    }

    /// Smooth screen over a direct socket: H.264, 30 fps, 6 frames in flight.
    public static let socketVideo = GlanceRequest(maxLongEdge: 1600, maxFramesPerSecond: 30, codec: .h264, window: 6, bitrateKbps: 2500)

    /// Sharp text: the display's own pixels (up to 2560 on the long edge) at about three times the bitrate.
    /// Uses about 1 MB a second, so it suits Wi-Fi more than cellular.
    public static let sharpVideo = GlanceRequest(maxLongEdge: 2560, maxFramesPerSecond: 30, codec: .h264, window: 6, bitrateKbps: 8000)
}

/// One H.264 access unit in AVCC form (4-byte length-prefixed NAL units).
public struct VideoChunk: Codable, Equatable, Sendable {
    public var seq: Int
    public var data: Data
    public var keyframe: Bool
    /// SPS and PPS (raw NAL units, no start codes), present on keyframes.
    public var parameterSets: [Data]?
    public var width: Int
    public var height: Int
    /// Presentation time in microseconds (host clock).
    public var ptsMicros: Int64
    public init(seq: Int, data: Data, keyframe: Bool, parameterSets: [Data]?, width: Int, height: Int, ptsMicros: Int64) {
        self.seq = seq
        self.data = data
        self.keyframe = keyframe
        self.parameterSets = parameterSets
        self.width = width
        self.height = height
        self.ptsMicros = ptsMicros
    }
}

public struct GlanceFrame: Codable, Equatable, Sendable {
    public var jpeg: Data
    public var width: Int
    public var height: Int
    public init(jpeg: Data, width: Int, height: Int) {
        self.jpeg = jpeg
        self.width = width
        self.height = height
    }
}

public struct HostInfo: Codable, Equatable, Sendable {
    public var hostName: String
    public var displays: [DisplayInfo]
    public var permissions: HostPermissions
    public var supportsDisplaySelection: Bool?

    public init(hostName: String, displays: [DisplayInfo], permissions: HostPermissions) {
        self.hostName = hostName
        self.displays = displays
        self.permissions = permissions
    }
}

public struct HostPermissions: Codable, Equatable, Sendable {
    public var screenRecording: Bool
    public var accessibility: Bool
    public init(screenRecording: Bool, accessibility: Bool) {
        self.screenRecording = screenRecording
        self.accessibility = accessibility
    }
}

public struct DisplayInfo: Codable, Equatable, Sendable, Identifiable {
    public var id: UInt32
    public var name: String
    public var widthPoints: Int
    public var heightPoints: Int
    public var isMain: Bool
    public init(id: UInt32, name: String, widthPoints: Int, heightPoints: Int, isMain: Bool) {
        self.id = id
        self.name = name
        self.widthPoints = widthPoints
        self.heightPoints = heightPoints
        self.isMain = isMain
    }
}

// MARK: - Control messages

/// Client -> host. Coordinates are normalized to the streamed display: (0,0) top-left, (1,1) bottom-right.
public enum InputEvent: Codable, Equatable, Sendable {
    case pointerMove(x: Double, y: Double)
    case pointerButton(button: MouseButton, down: Bool, x: Double, y: Double)
    /// Finger movement in points (UIKit axes). Content follows the finger, like scrolling on iOS.
    case scroll(dx: Double, dy: Double)
    /// Press-and-release of a key with modifiers (e.g. cmd+c, escape, return).
    case key(key: KeyName, modifiers: [Modifier])
    /// Insert literal text into whatever has focus on the Mac.
    case text(String, submit: Bool)
    /// Keep-alive + latency probe; host echoes it back as `HostEvent.pong`.
    case ping(sentAt: Double)
}

public enum MouseButton: String, Codable, Sendable { case left, right, middle }

public enum Modifier: String, Codable, Sendable, CaseIterable { case command, shift, option, control, function }

/// Named keys. Single characters ("a", "1", "/") are passed as `.character`.
public enum KeyName: Codable, Equatable, Sendable {
    case named(Named)
    case character(String)

    public enum Named: String, Codable, Sendable, CaseIterable {
        case escape, `return`, tab, space, delete, forwardDelete
        case up, down, left, right, home, end, pageUp, pageDown
        case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
    }
}

/// Host -> client over the control channel.
public enum HostEvent: Codable, Equatable, Sendable {
    case pong(sentAt: Double)
    case cursor(x: Double, y: Double)
    case notice(String)
}

// MARK: - Coding helpers

public enum OtoniCoding {
    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try encoder().encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}
