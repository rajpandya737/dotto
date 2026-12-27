import AVFoundation
import Testing
@testable import Dotto

struct SpectrumTests {
    private func tone(_ hz: Float, amplitude: Float) -> [Float] {
        (0..<Spectrum.frameCount).map { amplitude * sinf(2 * .pi * hz * Float($0) / 16_000) }
    }

    @Test func barsTrackPitchAndAmplitude() throws {
        let spectrum = Spectrum()
        spectrum.update(tone(250, amplitude: 0.008))
        let quiet = try #require(spectrum.bars.max())
        #expect(quiet > 0.1 && quiet < 0.7)
        spectrum.update(tone(250, amplitude: 0.10))
        let low = try #require(spectrum.bars.firstIndex(of: spectrum.bars.max()!))
        #expect(spectrum.bars[low] > quiet + 0.25)
        spectrum.update(tone(3_000, amplitude: 0.10))
        let high = try #require(spectrum.bars.firstIndex(of: spectrum.bars.max()!))
        #expect(high > low + 10)
        #expect(spectrum.bars.allSatisfy { $0.isFinite && (0...1).contains($0) })
    }

    @Test func silenceAndStalledInputSettle() {
        let spectrum = Spectrum()
        let silence = [Float](repeating: 0, count: Spectrum.frameCount)
        spectrum.update(silence)
        #expect(spectrum.bars.allSatisfy { $0 == 0 })
        for stopped in [silence, []] {
            spectrum.update(tone(625, amplitude: 0.5))
            #expect(spectrum.bars.contains(1))
            for _ in 0..<20 { spectrum.update(stopped) }
            #expect(spectrum.bars.allSatisfy { $0 == 0 })
        }
    }

    @Test func meterReadsWithoutConsumingTheUtterance() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        buffer.frameLength = 1024
        let sink = try Samples(input: format)
        let reference = try Samples(input: format)
        let spectrum = Spectrum()
        for packet in 0..<20 {
            for i in 0..<1024 {
                buffer.floatChannelData![0][i] = 0.1 * sinf(Float(packet * 1024 + i) * 0.08)
            }
            sink.consume(buffer)
            reference.consume(buffer)
            spectrum.update(sink.recentFrames(count: Spectrum.frameCount))
        }
        #expect(spectrum.bars.contains { $0 > 0.5 })
        let metered = try #require(sink.takeIfFinished(released: 0)).get()
        let unmetered = try #require(reference.takeIfFinished(released: 0)).get()
        #expect(metered == unmetered)
        #expect(sink.recentFrames(count: Spectrum.frameCount).isEmpty)
    }
}
