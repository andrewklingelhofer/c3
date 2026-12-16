import CoreMedia
import OtoniCore
import Foundation
import ScreenCaptureKit

/// Captures one display with ScreenCaptureKit and hands frames to `onFrame`
final class ScreenCapturer: NSObject, SCStreamOutput, SCStreamDelegate {
    struct Target {
        var displayID: CGDirectDisplayID
        /// Display bounds in global points (top-left origin). Used to map normalized input.
        var boundsInPoints: CGRect
        var pixelSize: CGSize
    }

    /// Called on the capture queue with each new frame and its timestamp in nanoseconds.
    var onFrame: ((CVPixelBuffer, Int64) -> Void)?
    /// Called on the audio queue with the Mac's sound as mono 16-bit PCM and its sample rate.
    /// Silence is not delivered.
    var onAudio: ((Data, Int) -> Void)?
    private let queue = DispatchQueue(label: "c3.capture", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "c3.capture.audio", qos: .userInitiated)
    private var stream: SCStream?
    /// Bumped by stop(), so a start() that's still awaiting ScreenCaptureKit knows it was cancelled.
    private var generation = 0
    private let genLock = NSLock()
    var onStop: ((Error?) -> Void)?

    /// Starts capturing. Returns what is being captured so input can be mapped back onto it.
    func start(displayID requested: CGDirectDisplayID?, maxLongEdge: Int, maxFramerate: Int) async throws -> Target {
        let gen = genLock.withLock { generation }
        try Task.checkCancellation()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mainID = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == (requested ?? mainID) }) ?? (requested == nil ? content.displays.first : nil) else {
            throw NSError(domain: "C3", code: 1, userInfo: [NSLocalizedDescriptionKey: "No display available to capture"])
        }

        let mode = CGDisplayCopyDisplayMode(display.displayID)
        let nativeW = CGFloat(mode?.pixelWidth ?? display.width * 2)
        let nativeH = CGFloat(mode?.pixelHeight ?? display.height * 2)
        let scale = min(1, CGFloat(maxLongEdge) / max(nativeW, nativeH))
        // Even dimensions keep the H.264 encoder happy.
        let w = Int(nativeW * scale) & ~1
        let h = Int(nativeH * scale) & ~1

        let config = SCStreamConfiguration()
        config.width = w
        config.height = h
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, maxFramerate)))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = true
        config.queueDepth = 5
        // The Mac's sound rides on the same capture. C3's own output (the phone's microphone, played into
        // the virtual device) is left out so it never loops back to the phone.
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = AudioChunk.sampleRate
        config.channelCount = 1

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try await stream.startCapture()
        // stop() ran while we were starting: don't leave a capture running that nobody will stop.
        guard genLock.withLock({
            guard generation == gen, !Task.isCancelled else { return false }
            self.stream = stream
            return true
        }) else {
            try? await stream.stopCapture()
            throw CancellationError()
        }

        return Target(displayID: display.displayID,
                      boundsInPoints: CGDisplayBounds(display.displayID),
                      pixelSize: CGSize(width: w, height: h))
    }

    func stop() {
        let s = genLock.withLock {
            generation += 1
            let active = stream
            stream = nil
            return active
        }
        Task { try? await s?.stopCapture() }
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio {
            deliverAudio(sampleBuffer)
            return
        }
        guard type == .screen, sampleBuffer.isValid, let pixelBuffer = sampleBuffer.imageBuffer else { return }
        onFrame?(pixelBuffer, Int64(DispatchTime.now().uptimeNanoseconds))
    }

    private func deliverAudio(_ sampleBuffer: CMSampleBuffer) {
        guard let onAudio, sampleBuffer.isValid,
              let format = sampleBuffer.formatDescription?.audioStreamBasicDescription,
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 else { return }
        // Normally the rate asked for above; macOS may still hand back its own.
        let rate = Int(format.mSampleRate)
        // Interleaved buffers hold every channel; take the first one.
        let step = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? 1 : max(1, Int(format.mChannelsPerFrame))
        try? sampleBuffer.withAudioBufferList { list, _ in
            guard let first = list.first, let raw = first.mData else { return }
            let samples = raw.assumingMemoryBound(to: Float32.self)
            let frames = Int(first.mDataByteSize) / MemoryLayout<Float32>.size / step
            guard frames > 0 else { return }
            var pcm = [Int16](repeating: 0, count: frames)
            var loud = false
            for i in 0..<frames {
                let v = max(-1, min(1, samples[i * step]))
                if abs(v) > 0.0005 { loud = true }
                pcm[i] = Int16(v * 32767).littleEndian
            }
            guard loud else { return }
            onAudio(pcm.withUnsafeBufferPointer { Data(buffer: $0) }, rate)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStop?(error)
    }
}
