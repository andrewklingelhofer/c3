import AVFoundation
import CoreMedia
import Foundation
import OtoniCore

/// Decodes H.264 sent over the signaling socket (tunnel/relay path) and shows it in every attached
/// AVSampleBufferDisplayLayer (the preview card and the full-screen view each have one).
/// Hardware decoding happens inside the display layer.
@MainActor
final class VideoSink {
    private var layers = NSHashTable<AVSampleBufferDisplayLayer>.weakObjects()
    var readyForDisplay: Bool { layers.allObjects.contains { $0.isReadyForDisplay } }
    private var lastSequence: Int?
    private var format: CMVideoFormatDescription?
    private(set) var size: CGSize = .zero
    var onNeedsKeyframe: (() -> Void)?

    func attach(_ layer: AVSampleBufferDisplayLayer) {
        guard !layers.contains(layer) else { return }
        layers.add(layer)
        layer.videoGravity = .resizeAspect
        onNeedsKeyframe?() // a fresh layer can only start from a keyframe
    }

    func detach(_ layer: AVSampleBufferDisplayLayer) {
        layers.remove(layer)
        layer.sampleBufferRenderer.flush()
    }

    func reset() {
        format = nil
        lastSequence = nil
        size = .zero
        for l in layers.allObjects { l.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil) }
    }

    /// Returns true when a frame was enqueued.
    @discardableResult
    func enqueue(_ chunk: VideoChunk) -> Bool {
        if !chunk.keyframe, let lastSequence, chunk.seq != lastSequence + 1 {
            self.lastSequence = nil
            format = nil
            onNeedsKeyframe?()
            return false
        }
        if chunk.keyframe, let sets = chunk.parameterSets, sets.count >= 2 {
            format = Self.makeFormat(sets)
            size = CGSize(width: chunk.width, height: chunk.height)
        }
        guard let format, let sample = Self.makeSample(chunk, format: format) else { return false }
        lastSequence = chunk.seq
        for l in layers.allObjects {
            let r = l.sampleBufferRenderer
            if r.status == .failed {
                r.flush()
                onNeedsKeyframe?()
            }
            r.enqueue(sample)
        }
        return true
    }

    private static func makeFormat(_ sets: [Data]) -> CMVideoFormatDescription? {
        var fmt: CMVideoFormatDescription?
        let datas = sets.map { [UInt8]($0) }
        var pointers: [UnsafePointer<UInt8>] = []
        var sizes: [Int] = []
        var buffers: [UnsafeMutablePointer<UInt8>] = []
        for d in datas {
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: d.count)
            p.initialize(from: d, count: d.count)
            buffers.append(p)
            pointers.append(UnsafePointer(p))
            sizes.append(d.count)
        }
        defer { buffers.forEach { $0.deallocate() } }
        CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
                                                            parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &fmt)
        return fmt
    }

    private static func makeSample(_ chunk: VideoChunk, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        let len = chunk.data.count
        guard len > 0, CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: len, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: len, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block else { return nil }
        let copied = chunk.data.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: len)
        }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: chunk.ptsMicros, timescale: 1_000_000), decodeTimeStamp: .invalid)
        var size = len
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
                                        sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr,
              let sample else { return nil }
        // Show frames as soon as they're decoded (no clock sync needed for a screen).
        if let atts = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(atts) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(atts, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}
