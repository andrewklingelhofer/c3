// Small in-memory host for the Node interoperability test. No screen, input or Keychain access.
import Foundation
import CryptoKit

final class Store: HostTrustStore {
    let token = OtoniCrypto.randomBytes(32)
    var used = false
    var devices: [String: Data] = [:]
    func inviteToken(id: String) -> Data? { id == "once" && !used ? token : nil }
    func consumeInvite(id: String) { used = true }
    func publicKey(forDevice id: String) -> Data? { devices[id] }
    func trust(deviceId: String, deviceName: String, publicKey: Data) { devices[deviceId] = publicKey }
}

@main enum TestHost {
    static func output(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    static func send(_ message: WireMessage) throws {
        output(String(decoding: try OtoniCoding.encode(message), as: UTF8.self))
    }

    static func receive() throws -> WireMessage {
        guard let line = readLine() else { exit(0) }
        return try OtoniCoding.decode(WireMessage.self, from: Data(line.utf8))
    }

    static func main() throws {
        let store = Store()
        let key = Curve25519.KeyAgreement.PrivateKey()
        let invite = PairingInvite(hostId: "mac", hostName: "Test + Mac", hostPublicKey: key.publicKey.rawRepresentation,
                                   inviteId: "once", token: store.token, port: 7420, addresses: ["192.168.1.4", "100.65.0.1"])
        output(invite.url.absoluteString)
        for attempt in 0..<2 {
            let host = HostHandshake(hostId: invite.hostId, hostName: invite.hostName, privateKey: key, store: store)
            var steps = host.handle(try receive())
            if attempt == 0 {
                precondition(host.awaitingApproval == "Windows" && store.used)
                steps = host.approve(true)
            }
            guard case .send(let challenge) = steps.first else { fatalError("Expected challenge") }
            try send(challenge)
            guard case .established(_, _, var channel) = host.handle(try receive()).first else { fatalError("Expected auth") }
            let info = HostInfo(hostName: invite.hostName, displays: [.init(id: 8, name: "Main", widthPoints: 1280, heightPoints: 720, isMain: true)],
                                permissions: .init(screenRecording: true, accessibility: true))
            try send(channel.seal(.hostInfo(info)))
            func next() throws -> SessionMessage {
                guard case .sealed(let packet) = try receive() else { fatalError("Expected sealed packet") }
                return try channel.open(packet)
            }
            for preset in [GlanceRequest.sharpVideo, .socketVideo] {
                var expected = preset
                expected.adaptive = true
                precondition(try! next() == .startGlance(expected))
            }
            for codec in [GlanceRequest.Codec.h264, .jpeg] {
                guard case .startGlance(let request) = try next(), request.isSupported, request.codec == codec
                else { fatalError("Unsupported screen request") }
            }
            try send(channel.seal(.frame(.init(jpeg: Data([1, 2, 3]), width: 1, height: 1))))
            precondition(try! next() == .frameAck)
            precondition(try! next() == .input(.pointerButton(button: .left, down: true, x: 0.3, y: 0.6)))
            precondition(try! next() == .input(.key(key: .character("c"), modifiers: [.command])))
            precondition(try! next() == .input(.key(key: .named(.tab), modifiers: [.command, .shift])))
            precondition(try! next() == .input(.key(key: .named(.f4), modifiers: [.option])))
            precondition(try! next() == .input(.key(key: .named(.f11), modifiers: [])))
            precondition(try! next() == .input(.text("é", submit: false)))
            precondition(try! next() == .bye(reason: nil))
            try send(channel.seal(.bye(reason: "OK")))
        }
    }
}
