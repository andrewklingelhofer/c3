import AudioToolbox
import CoreAudio
import Foundation
import OtoniCore

/// Plays the phone's microphone into a virtual audio device (BlackHole), so Mac apps that use that device
/// as their input hear it. C3 never plays it on the Mac's speakers.
///
/// Uses an output-only audio queue: it never opens an input, so macOS does not ask for microphone access.
@MainActor
final class MicSink {
    static let shared = MicSink()

    /// Bytes queued but not played yet. Shared with the audio queue's callback thread.
    private final class Backlog: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes = 0
        func add(_ n: Int) { lock.withLock { bytes = max(0, bytes + n) } }
        func reset() { lock.withLock { bytes = 0 } }
        var value: Int { lock.withLock { bytes } }
    }

    private var queue: AudioQueueRef?
    private var sampleRate = 0
    private var idle: Timer?
    private let backlog = Backlog()

    /// Returns a message for the phone when the audio can't be played.
    func play(_ chunk: AudioChunk) -> String? {
        if queue == nil || sampleRate != chunk.sampleRate {
            if let problem = start(sampleRate: chunk.sampleRate) { return problem }
        }
        guard let queue else { return nil }
        // More than 300 ms waiting: drop this chunk rather than fall further behind.
        guard backlog.value < sampleRate * 2 * 3 / 10 else { return nil }
        var buffer: AudioQueueBufferRef?
        guard AudioQueueAllocateBuffer(queue, UInt32(chunk.pcm.count), &buffer) == noErr, let buffer else { return nil }
        chunk.pcm.copyBytes(to: buffer.pointee.mAudioData.assumingMemoryBound(to: UInt8.self), count: chunk.pcm.count)
        buffer.pointee.mAudioDataByteSize = UInt32(chunk.pcm.count)
        backlog.add(chunk.pcm.count)
        if AudioQueueEnqueueBuffer(queue, buffer, 0, nil) != noErr {
            backlog.add(-chunk.pcm.count)
            AudioQueueFreeBuffer(queue, buffer)
        }
        idle?.invalidate()
        idle = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        return nil
    }

    func stop() {
        idle?.invalidate()
        idle = nil
        if let queue { AudioQueueDispose(queue, true) }
        queue = nil
        sampleRate = 0
        backlog.reset()
    }

    private func start(sampleRate rate: Int) -> String? {
        stop()
        guard let uid = Self.virtualDeviceUID() else {
            return "No virtual audio device on the Mac. Install BlackHole 2ch to use the microphone."
        }
        var format = AudioStreamBasicDescription(
            mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var new: AudioQueueRef?
        let played: AudioQueueOutputCallback = { context, queue, buffer in
            if let context {
                Unmanaged<Backlog>.fromOpaque(context).takeUnretainedValue().add(-Int(buffer.pointee.mAudioDataByteSize))
            }
            AudioQueueFreeBuffer(queue, buffer)
        }
        guard AudioQueueNewOutput(&format, played, Unmanaged.passUnretained(backlog).toOpaque(), nil, nil, 0, &new) == noErr,
              let new else { return "The Mac could not open an audio queue." }
        var device = uid as CFString
        guard AudioQueueSetProperty(new, kAudioQueueProperty_CurrentDevice, &device, UInt32(MemoryLayout<CFString>.size)) == noErr,
              AudioQueueStart(new, nil) == noErr else {
            AudioQueueDispose(new, true)
            return "The Mac could not open its virtual audio device."
        }
        queue = new
        sampleRate = rate
        return nil
    }

    /// The UID of the first output-capable device whose name contains "BlackHole".
    private static func virtualDeviceUID() -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return nil }
        for id in ids {
            guard let name = string(id, kAudioObjectPropertyName), name.localizedCaseInsensitiveContains("BlackHole") else { continue }
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                     mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0 else { continue }
            if let uid = string(id, kAudioDevicePropertyDeviceUID) { return uid }
        }
        return nil
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
