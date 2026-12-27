import AVFoundation
import Testing
@testable import Dotto

struct LiveMeterTests {
    @Test func snapshotContainsNewestFramesInOrder() {
        let meter = LiveMeter(sampleRate: 48_000)
        var out = [Float](repeating: -1, count: Spectrum.frameCount)
        #expect(!meter.read(into: &out))
        let frames = (1...4096).map(Float.init)
        var offset = 0
        for count in [160, 480, 512, 1920, 1024] {
            frames.withUnsafeBufferPointer { meter.push($0.baseAddress! + offset, count: count) }
            offset += count
            #expect(meter.read(into: &out))
            let padded = [Float](repeating: 0, count: Spectrum.frameCount) + frames.prefix(offset)
            #expect(out == Array(padded.suffix(Spectrum.frameCount)))
        }
    }

    @Test func speechReachesMeterBeforeFirstRecognitionPacket() throws {
        for rate in [16_000, 24_000, 44_100, 48_000, 96_000] {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1))
            let samples = try Samples(input: format)
            let meter = try #require(samples.meter)
            let data = (0..<(rate / 50)).map { Float(0.2 * sin(2 * .pi * 440 * Double($0) / Double(rate))) }
            data.withUnsafeBufferPointer { meter.push($0.baseAddress!, count: $0.count) }
            var frames = [Float](repeating: 0, count: Spectrum.frameCount)
            #expect(meter.read(into: &frames))
            #expect(samples.recentFrames(count: Spectrum.frameCount).isEmpty)
            let spectrum = Spectrum()
            spectrum.update(frames, sampleRate: meter.sampleRate)
            #expect(spectrum.bars.contains { $0 > 0.2 })
            #expect(spectrum.bars.allSatisfy { $0.isFinite && (0...1).contains($0) })
        }
    }

    @Test func decayIsIndependentOfRefreshRate() {
        let slow = Spectrum()
        let fast = Spectrum()
        let tone = (0..<Spectrum.frameCount).map { Float(sin(Double($0) * 0.4)) }
        slow.update(tone)
        fast.update(tone)
        for _ in 0..<3 { slow.update([], interval: 1.0 / 30) }
        for _ in 0..<6 { fast.update([], interval: 1.0 / 60) }
        #expect(zip(slow.bars, fast.bars).allSatisfy { abs($0 - $1) < 0.0001 })
    }
}
