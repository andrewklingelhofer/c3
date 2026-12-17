import CoreImage
import Foundation
import OtoniCore
import VideoToolbox

/// Screen over the direct encrypted socket. Two codecs:
///
/// - `.h264`: hardware H.264 in low-latency mode (no B-frames), ~2.5 Mbps, up to 30 fps. Smooth.
/// - `.jpeg`: independent snapshots. Simple, robust, heavier per frame.
///
/// Flow control: at most `window` frames in flight; the phone acks each one. When the window is
/// full, new screen frames are skipped *before* encoding (so H.264 never loses a reference frame),
/// which means a slow link gets a lower frame rate instead of growing delay.
final class GlanceStreamer {
    private let request: GlanceRequest
    private let codec: GlanceRequest.Codec
    private var pacing: VideoPacing
    private var sentAt: [UInt64] = []
    private let capturer = ScreenCapturer()
    private let queue = DispatchQueue(label: "c3.glance", qos: .userInitiated)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var latest: CVPixelBuffer?
    private var latestTime: Int64 = 0
    private var dirty = false
    private var inFlight = 0
    private var lastSentAt: UInt64 = 0
    private var stopped = false
    private var pumpScheduled = false

    // H.264
    private var session: VTCompressionSession?
    private var seq = 0
    private var forceKeyframe = true

    /// Called on the main queue.
    var onFrame: ((GlanceFrame) -> Void)?
    var onVideo: ((VideoChunk) -> Void)?
    var onFailure: ((String) -> Void)?
    /// The Mac's sound, only while `sendsAudio` is on.
    var onAudio: ((AudioChunk) -> Void)?
    private let audioLock = NSLock()
    private var audioEnabled = false
    private var audioSeq = 0
    var sendsAudio: Bool {
        get { audioLock.withLock { audioEnabled } }
        set { audioLock.withLock { audioEnabled = newValue } }
    }

    init(request: GlanceRequest) {
        self.request = request
        codec = request.codec ?? .jpeg
        pacing = VideoPacing(kbps: min(12_000, max(1, request.bitrateKbps ?? 2500)),
                             window: min(12, max(1, request.window ?? 1)))
    }

    func start(injector: InputInjector) async throws {
        capturer.onStop = { [weak self] error in
            DispatchQueue.main.async {
                self?.onFailure?(error?.localizedDescription ?? "Screen capture stopped.")
            }
        }
        capturer.onFrame = { [weak self] buffer, ts in
            guard let self else { return }
            self.queue.async {
                self.latest = buffer
                self.latestTime = ts
                self.dirty = true
                self.pump()
            }
        }
        capturer.onAudio = { [weak self] pcm, rate in
            guard let self, let seq = self.audioLock.withLock({ () -> Int? in
                guard self.audioEnabled else { return nil }
                self.audioSeq += 1
                return self.audioSeq
            }) else { return }
            DispatchQueue.main.async { self.onAudio?(AudioChunk(seq: seq, sampleRate: rate, pcm: pcm)) }
        }
        let fps = max(1, Int(request.maxFramesPerSecond.rounded(.up)))
        let target = try await capturer.start(displayID: request.displayId, maxLongEdge: request.maxLongEdge, maxFramerate: fps)
        queue.async {
            guard !self.stopped else { return }
            injector.setTarget(bounds: target.boundsInPoints)
        }
    }

    func ack() {
        queue.async {
            if self.request.adaptive == true, self.codec == .h264 {
                guard !self.sentAt.isEmpty else { return }
                let elapsed = DispatchTime.now().uptimeNanoseconds - self.sentAt.removeFirst()
                let old = self.pacing.kbps
                self.pacing.observe(milliseconds: Double(elapsed) / 1e6, fps: self.request.maxFramesPerSecond)
                if let session = self.session, old != self.pacing.kbps {
                    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate,
                                         value: (self.pacing.kbps * 1000) as CFNumber)
                }
            }
            self.inFlight = max(0, self.inFlight - 1)
            self.pump()
        }
    }

    func stop() {
        queue.async {
            self.stopped = true
            if let s = self.session {
                VTCompressionSessionInvalidate(s)
                self.session = nil
            }
        }
        capturer.stop()
    }

    /// Runs on `queue`.
    private func pump() {
        guard !stopped, inFlight < pacing.window, dirty, let buffer = latest else { return }
        let minInterval = UInt64(1_000_000_000 / max(0.5, request.maxFramesPerSecond))
        let now = DispatchTime.now().uptimeNanoseconds
        if now - lastSentAt < minInterval {
            if !pumpScheduled {
                pumpScheduled = true
                queue.asyncAfter(deadline: .now() + .nanoseconds(Int(minInterval - (now - lastSentAt)))) { [weak self] in
                    self?.pumpScheduled = false
                    self?.pump()
                }
            }
            return
        }
        dirty = false
        lastSentAt = now
        inFlight += 1
        switch codec {
        case .jpeg: sendJPEG(buffer)
        case .h264: encodeH264(buffer, time: latestTime)
        }
    }

    // MARK: JPEG

    private func sendJPEG(_ buffer: CVPixelBuffer) {
        let image = CIImage(cvPixelBuffer: buffer)
        let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): request.jpegQuality]
        guard let jpeg = ciContext.jpegRepresentation(of: image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: options) else {
            inFlight -= 1
            return
        }
        let frame = GlanceFrame(jpeg: jpeg, width: Int(image.extent.width), height: Int(image.extent.height))
        DispatchQueue.main.async { [weak self] in self?.onFrame?(frame) }
    }

    // MARK: H.264

    private func makeSession(width: Int, height: Int) -> VTCompressionSession? {
        let spec: [CFString: Any] = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true]
        var s: VTCompressionSession?
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
                                         encoderSpecification: spec as CFDictionary, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                         outputCallback: nil, refcon: nil, compressionSessionOut: &s) == noErr, let s else { return nil }
        let bitrate = pacing.kbps * 1000
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: 4 as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: request.maxFramesPerSecond as CFNumber)
        VTCompressionSessionPrepareToEncodeFrames(s)
        return s
    }

    private func encodeH264(_ buffer: CVPixelBuffer, time: Int64) {
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        if session == nil {
            session = makeSession(width: w, height: h)
            forceKeyframe = true
        }
        guard let session else {
            DispatchQueue.main.async { [weak self] in
                self?.onFailure?("H.264 is unavailable. Select JPEG snapshots in Connection & Controls.")
            }
            inFlight -= 1
            return
        }
        let props: CFDictionary? = forceKeyframe ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        forceKeyframe = false
        let pts = CMTime(value: time / 1000, timescale: 1_000_000)
        let st = VTCompressionSessionEncodeFrame(session, imageBuffer: buffer, presentationTimeStamp: pts, duration: .invalid,
                                                 frameProperties: props, infoFlagsOut: nil) { [weak self] status, _, sample in
            guard let self else { return }
            self.queue.async {
                guard status == noErr, let sample, let chunk = self.makeChunk(sample, width: w, height: h) else {
                    self.inFlight = max(0, self.inFlight - 1)
                    self.forceKeyframe = true
                    return
                }
                guard !self.stopped else { return }
                if self.request.adaptive == true { self.sentAt.append(DispatchTime.now().uptimeNanoseconds) }
                DispatchQueue.main.async { self.onVideo?(chunk) }
            }
        }
        if st != noErr {
            inFlight -= 1
            forceKeyframe = true
        }
    }

    private func makeChunk(_ sample: CMSampleBuffer, width: Int, height: Int) -> VideoChunk? {
        guard let block = sample.dataBuffer, let data = try? block.dataBytes() else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let keyframe = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        var sets: [Data]?
        if keyframe, let fmt = sample.formatDescription {
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                               parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
            sets = (0..<count).compactMap { i in
                var ptr: UnsafePointer<UInt8>?
                var len = 0
                guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: i, parameterSetPointerOut: &ptr,
                                                                         parameterSetSizeOut: &len, parameterSetCountOut: nil,
                                                                         nalUnitHeaderLengthOut: nil) == noErr, let ptr else { return nil }
                return Data(bytes: ptr, count: len)
            }
        }
        seq += 1
        return VideoChunk(seq: seq, data: data, keyframe: keyframe, parameterSets: sets, width: width, height: height,
                          ptsMicros: sample.presentationTimeStamp.convertScale(1_000_000, method: .default).value)
    }

    /// The phone lost sync (e.g. dropped a frame); start over from a keyframe.
    func requestKeyframe() {
        queue.async {
            self.forceKeyframe = true
            // A newly attached display also needs a picture on a static desktop.
            if !self.dirty, self.latest != nil {
                self.latestTime = Int64(DispatchTime.now().uptimeNanoseconds)
                self.dirty = true
                self.pump()
            }
        }
    }
}
