import Accelerate
import Foundation

/// The recorder already converts to 16 kHz mono. Analyze just the last 64 ms
/// on the UI clock, never in the audio callback.
final class Spectrum {
    static let frameCount = 1_024
    static let barCount = 27
    private let fft = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                                     count: frameCount, isHalfWindow: false)
    private var real = [Float](repeating: 0, count: frameCount / 2)
    private var imaginary = [Float](repeating: 0, count: frameCount / 2)
    private(set) var bars = [Float](repeating: 0, count: barCount)

    // Logarithmic bands from 78 Hz to 6.4 kHz. Each bin spans 15.625 Hz.
    private static let edges = (0...barCount).map { i in
        Int((5 * pow(82.0, Double(i) / Double(barCount))).rounded())
    }

    deinit { vDSP_destroy_fftsetup(fft) }

    func update(_ frames: [Float]) {
        let fresh = frames.count == Self.frameCount
        if fresh {
            for i in real.indices {
                real[i] = frames[2 * i] * window[2 * i]
                imaginary[i] = frames[2 * i + 1] * window[2 * i + 1]
            }
            real.withUnsafeMutableBufferPointer { r in
                imaginary.withUnsafeMutableBufferPointer { im in
                    var data = DSPSplitComplex(realp: r.baseAddress!, imagp: im.baseAddress!)
                    vDSP_fft_zrip(fft, &data, 1, 10, FFTDirection(FFT_FORWARD))
                }
            }
        }
        for band in bars.indices {
            var power: Float = 0
            if fresh {
                for bin in Self.edges[band]..<Self.edges[band + 1] {
                    power += real[bin] * real[bin] + imaginary[bin] * imaginary[bin]
                }
            }
            // A full-scale sine has a peak of N/2 with this window and real FFT.
            let db = 10 * log10f(max(1e-9, power / (512 * 512)))
            let level = max(0, min(1, (db + 66) / 48))
            // Fast attack, short release. Silence and missing input both decay to zero.
            bars[band] = max(level, max(0, bars[band] * 0.79 - 0.012))
        }
    }
}
