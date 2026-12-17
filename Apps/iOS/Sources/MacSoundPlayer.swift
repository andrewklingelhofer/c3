import AVFoundation
import OtoniCore

/// Plays the Mac's sound on the phone as it arrives.
@MainActor
final class MacSoundPlayer {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var format: AVAudioFormat?
    private let lock = NSLock()
    /// Frames scheduled but not played yet. Bounds the delay when the network delivers in bursts.
    private var queuedFrames = 0

    func play(_ chunk: AudioChunk) {
        if engine == nil || format?.sampleRate != Double(chunk.sampleRate) {
            guard start(sampleRate: Double(chunk.sampleRate)) else { return }
        }
        guard let engine, let player, let format else { return }
        // The audio session changed under us (for example the microphone started): start again.
        if !engine.isRunning {
            guard (try? engine.start()) != nil else { return }
            lock.withLock { queuedFrames = 0 }
        }
        if !player.isPlaying { player.play() }
        let frames = chunk.pcm.count / 2
        // More than 400 ms waiting: drop this chunk rather than fall further behind the picture.
        guard lock.withLock({ queuedFrames }) < Int(format.sampleRate * 0.4),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let out = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        chunk.pcm.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for i in 0..<frames { out[0][i] = Float(Int16(littleEndian: samples[i])) / 32768 }
        }
        lock.withLock { queuedFrames += frames }
        player.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.queuedFrames = max(0, self.queuedFrames - frames) }
        }
    }

    func stop() {
        player?.stop()
        engine?.stop()
        engine = nil
        player = nil
        format = nil
        lock.withLock { queuedFrames = 0 }
    }

    private func start(sampleRate: Double) -> Bool {
        stop()
        let session = AVAudioSession.sharedInstance()
        // Leave the category alone while the microphone holds a play-and-record session.
        if session.category != .playAndRecord { try? session.setCategory(.playback, mode: .default) }
        try? session.setActive(true)
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false) else { return false }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        guard (try? engine.start()) != nil else { return false }
        player.play()
        self.engine = engine
        self.player = player
        self.format = format
        return true
    }
}
