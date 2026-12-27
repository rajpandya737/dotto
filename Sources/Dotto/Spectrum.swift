import Accelerate
import Foundation

/// Analyze the latest 1,024 frames at the source rate, outside the audio callback.
final class Spectrum {
    static let frameCount = 1_024
    static let barCount = 27
    private let fft = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                                     count: frameCount, isHalfWindow: false)
    private var real = [Float](repeating: 0, count: frameCount / 2)
    private var imaginary = [Float](repeating: 0, count: frameCount / 2)
    private(set) var bars = [Float](repeating: 0, count: barCount)

    private var edges: [Int] = []
    private var rate: Double = 0

    // Keep the bands near 78 Hz ... 6.4 kHz across laptop and headset rates.
    // Reserve at least one FFT bin for each band, excluding the DC component.
    private func configure(sampleRate: Double) {
        rate = sampleRate
        edges.removeAll(keepingCapacity: true)
        let maxFrequency = min(6_400, rate / 2)
        for i in 0...Self.barCount {
            let hz = 78 * pow(maxFrequency / 78, Double(i) / Double(Self.barCount))
            let bin = Int((hz * Double(Self.frameCount) / rate).rounded())
            let lower = (edges.last ?? 0) + 1
            edges.append(min(Self.frameCount / 2 - Self.barCount + i, max(lower, bin)))
        }
    }

    deinit { vDSP_destroy_fftsetup(fft) }

    func update(_ frames: [Float], sampleRate: Double = 16_000, interval: Double = 1.0 / 30) {
        let fresh = frames.count == Self.frameCount && sampleRate >= 8_000 && sampleRate.isFinite
        if fresh && rate != sampleRate { configure(sampleRate: sampleRate) }
        let decay = Float(pow(0.79, min(0.25, max(0, interval)) * 30))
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
                for bin in edges[band]..<edges[band + 1] {
                    power += real[bin] * real[bin] + imaginary[bin] * imaginary[bin]
                }
            }
            // A full-scale sine has a peak of N/2 with this window and real FFT.
            let db = 10 * log10f(max(1e-9, power / (512 * 512)))
            let level = max(0, min(1, (db + 66) / 48))
            // Fast attack, short release. Silence and missing input both decay to zero.
            bars[band] = max(level, max(0, bars[band] * decay - 0.057 * (1 - decay)))
        }
    }
}
