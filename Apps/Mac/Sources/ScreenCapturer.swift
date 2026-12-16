import CoreMedia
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
    private let queue = DispatchQueue(label: "c3.capture", qos: .userInteractive)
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
        config.capturesAudio = false

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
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
        guard type == .screen, sampleBuffer.isValid, let pixelBuffer = sampleBuffer.imageBuffer else { return }
        onFrame?(pixelBuffer, Int64(DispatchTime.now().uptimeNanoseconds))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStop?(error)
    }
}
