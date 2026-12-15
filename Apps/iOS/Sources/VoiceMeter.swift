import Accelerate
import AVFoundation
import Foundation

/// Turns raw microphone buffers into a lively, well-scaled voice visualization.
///
/// - Loudness is measured as RMS in dBFS (not raw peak), which matches how loud speech *sounds*.
/// - A small FFT (vDSP, 1024 points, Hann window) splits each buffer into voice bands (~90 Hz–5 kHz,
///   log-spaced), so each bar follows a different part of your voice instead of all moving together.
/// - Auto-gain: it tracks the room's noise floor and your recent loudest speech, and maps that range to
///   0…1. Normal speaking volume fills the bars; a quiet room stays flat. (iOS voice processing lowers
///   levels a lot, which is why fixed thresholds looked dead.)
///
/// Not thread-safe: use from the audio tap thread only.
final class VoiceMeter {
    static let bandCount = 8
    private static let fftSize = 1024
    private static let log2n = vDSP_Length(10)

    private let fft = vDSP.FFT(log2n: VoiceMeter.log2n, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: VoiceMeter.fftSize, isHalfWindow: false)
    private var samples = [Float](repeating: 0, count: VoiceMeter.fftSize)
    private var real = [Float](repeating: 0, count: VoiceMeter.fftSize / 2)
    private var imag = [Float](repeating: 0, count: VoiceMeter.fftSize / 2)
    private var mags = [Float](repeating: 0, count: VoiceMeter.fftSize / 2)

    // Adaptive range (dB).
    private var floorDb: Float = -60
    private var peakDb: Float = -30
    private var bandFloor = [Float](repeating: -90, count: VoiceMeter.bandCount)
    private var bandPeak = [Float](repeating: -40, count: VoiceMeter.bandCount)

    /// Returns (level 0…1, bands 0…1).
    func process(_ buffer: AVAudioPCMBuffer) -> (Float, [Float]) {
        guard let ch = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return (0, []) }
        let n = Int(buffer.frameLength)
        let sampleRate = Float(buffer.format.sampleRate)

        // Loudness (RMS dBFS) with adaptive floor/peak.
        var rms: Float = 0
        vDSP_rmsqv(ch, 1, &rms, vDSP_Length(n))
        let db = 20 * log10(max(rms, 1e-7))
        floorDb = db < floorDb ? db : min(floorDb + 0.05, db)            // floor follows quiet quickly, rises slowly
        peakDb = db > peakDb ? db : max(peakDb - 0.15, floorDb + 18)      // peak follows speech, decays slowly
        let speaking = db > floorDb + 6
        // 6 dB headroom above recent peaks + a gentle curve, so speech moves around 0.5–0.9 instead of pinning at 1.
        let level: Float = speaking ? pow(min(1, max(0, (db - floorDb - 6) / max(10, peakDb - floorDb))), 1.3) : 0

        // Spectrum: last 1024 samples, windowed.
        let count = min(n, Self.fftSize)
        samples.withUnsafeMutableBufferPointer { dst in
            for i in 0..<Self.fftSize { dst[i] = 0 }
            for i in 0..<count { dst[Self.fftSize - count + i] = ch[n - count + i] }
        }
        vDSP.multiply(samples, window, result: &samples)
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                samples.withUnsafeBufferPointer { sp in
                    sp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: Self.fftSize / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(Self.fftSize / 2))
                    }
                }
                fft.forward(input: split, output: &split)
                mags.withUnsafeMutableBufferPointer { mp in
                    vDSP_zvmags(&split, 1, mp.baseAddress!, 1, vDSP_Length(Self.fftSize / 2))
                }
            }
        }

        // Log-spaced voice bands, each with its own adaptive range.
        let binHz = sampleRate / Float(Self.fftSize)
        let lo: Float = 90, hi: Float = 5000
        var bands = [Float](repeating: 0, count: Self.bandCount)
        for b in 0..<Self.bandCount {
            let f0 = lo * pow(hi / lo, Float(b) / Float(Self.bandCount))
            let f1 = lo * pow(hi / lo, Float(b + 1) / Float(Self.bandCount))
            let i0 = max(1, Int(f0 / binHz)), i1 = min(mags.count - 1, max(i0 + 1, Int(f1 / binHz)))
            var sum: Float = 0
            for i in i0..<i1 { sum += mags[i] }
            let bdb = 10 * log10(max(sum / Float(i1 - i0), 1e-12))
            bandFloor[b] = bdb < bandFloor[b] ? bdb : min(bandFloor[b] + 0.05, bdb)
            bandPeak[b] = bdb > bandPeak[b] ? bdb : max(bandPeak[b] - 0.2, bandFloor[b] + 20)
            let v = (bdb - bandFloor[b] - 4) / max(12, bandPeak[b] - bandFloor[b] + 4)
            bands[b] = speaking ? pow(min(1, max(0, v)), 1.4) * (0.55 + 0.45 * level) : 0
        }
        return (level, bands)
    }
}
