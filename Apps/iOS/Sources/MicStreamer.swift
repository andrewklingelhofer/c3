import AVFoundation
import OtoniCore

/// Captures the phone's microphone and hands out mono 16-bit PCM at `AudioChunk.sampleRate`.
@MainActor
final class MicStreamer {
    private let engine = AVAudioEngine()
    private var running = false

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// `onChunk` is called on the main queue with about 20 ms of audio at a time.
    func start(onChunk: @escaping @MainActor (Data) -> Void) throws {
        guard !running else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker])
        try session.setActive(true)

        let input = engine.inputNode
        let source = input.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(AudioChunk.sampleRate), channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: source, to: target) else {
            throw NSError(domain: "C3.Mic", code: 1, userInfo: [NSLocalizedDescriptionKey: "No usable microphone."])
        }
        let ratio = target.sampleRate / source.sampleRate
        input.installTap(onBus: 0, bufferSize: 1024, format: source) { buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var given = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if given {
                    status.pointee = .noDataNow
                    return nil
                }
                given = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, out.frameLength > 0, let samples = out.int16ChannelData else { return }
            let pcm = Data(bytes: samples[0], count: Int(out.frameLength) * MemoryLayout<Int16>.size)
            DispatchQueue.main.async { MainActor.assumeIsolated { onChunk(pcm) } }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        running = true
    }

    func stop() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        // Back to playback only, so the Mac's sound keeps playing at full quality.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }
}
