import AVFoundation
import Foundation

/// Streams the iPhone microphone as 16 kHz mono 16-bit PCM in 40 ms chunks (~256 kbps).
/// The Mac plays it into "Otoni Microphone", which Skydive listens to.
@MainActor
final class VoiceStreamer: ObservableObject {
    static let sampleRate = 16_000

    @Published private(set) var isStreaming = false
    @Published private(set) var level: Float = 0
    /// Voice bands 0…1 for the waveform (see VoiceMeter).
    @Published private(set) var bands: [Float] = Array(repeating: 0, count: VoiceMeter.bandCount)
    @Published private(set) var error: String?

    /// Called on the main queue with each chunk.
    var onChunk: ((Data) -> Void)?

    private let engine = AVAudioEngine()
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(VoiceStreamer.sampleRate), channels: 1, interleaved: true)!
    private let chunkBytes = VoiceStreamer.sampleRate / 25 * 2 // 40 ms

    private var interruptionObserver: NSObjectProtocol?

    /// A call or Siri takes the mic away without stopping the engine cleanly. Treat it as a stop so
    /// `isStreaming` is truthful and the voice session restarts the mic when the interruption ends.
    private func observeInterruptions() {
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor in self?.stop() }
        }
    }

    func start() async -> Bool {
        observeInterruptions()
        guard !isStreaming else { return true }
        error = nil
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "Allow the microphone for Otoni in Settings."
            return false
        }
        do {
            let session = AVAudioSession.sharedInstance()
            // voiceChat turns on Apple's echo cancellation, noise suppression and gain control.
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)

            let input = engine.inputNode
            let inFormat = input.outputFormat(forBus: 0)
            guard let converter = AVAudioConverter(from: inFormat, to: target) else { throw StreamError("Unsupported microphone format") }
            let target = self.target
            let chunkBytes = self.chunkBytes
            var pending = Data()
            let meter = VoiceMeter()

            input.installTap(onBus: 0, bufferSize: 1024, format: inFormat) { [weak self] buffer, _ in
                let (lvl, bands) = meter.process(buffer)
                let ratio = target.sampleRate / inFormat.sampleRate
                let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
                guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
                var fed = false
                var err: NSError?
                converter.convert(to: out, error: &err) { _, status in
                    if fed { status.pointee = .noDataNow; return nil }
                    fed = true
                    status.pointee = .haveData
                    return buffer
                }
                guard err == nil, out.frameLength > 0, let ch = out.int16ChannelData else { return }
                let n = Int(out.frameLength)
                pending.append(Data(bytes: ch[0], count: n * 2))
                var chunks: [Data] = []
                while pending.count >= chunkBytes {
                    chunks.append(pending.prefix(chunkBytes))
                    pending.removeFirst(chunkBytes)
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.level = lvl
                    if !bands.isEmpty { self.bands = bands }
                    chunks.forEach { self.onChunk?($0) }
                }
            }
            engine.prepare()
            try engine.start()
            isStreaming = true
            return true
        } catch {
            self.error = error.localizedDescription
            stop()
            return false
        }
    }

    func stop() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        isStreaming = false
        level = 0
        bands = Array(repeating: 0, count: VoiceMeter.bandCount)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

private struct StreamError: LocalizedError {
    var errorDescription: String?
    init(_ s: String) { errorDescription = s }
}
