import AVFoundation
import Testing
@testable import Dotto

struct MicrophoneTests {
    private func route(_ device: AudioDeviceID? = 1, rate: Double = 48_000,
                       channels: AVAudioChannelCount = 1) throws -> CaptureRoute {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        return CaptureRoute(device: device, format: format)
    }

    private func silence(_ format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        buffer.frameLength = 1024
        let channel = try #require(buffer.floatChannelData?[0])
        channel.update(repeating: 0, count: 1024)
        return buffer
    }

    @Test func startupNoticeKeepsAudioFromTheSameMic() throws {
        let expected = try route()
        let active = try route()
        let sink = try Samples(input: expected.format)
        let buffer = try silence(active.format)
        #expect(expected.check(active, samples: sink, since: nil) == .verifyAudio)
        let notice = ProcessInfo.processInfo.systemUptime
        for _ in 0..<16 { sink.consume(buffer) }
        #expect(expected.check(active, samples: sink, since: notice) == .capturing)
        let samples = try #require(sink.takeIfFinished(released: 0)).get()
        #expect(samples.count >= 4_000)
    }

    @Test func oldAudioCannotHideAStalledTap() throws {
        let expected = try route()
        let sink = try Samples(input: expected.format)
        sink.consume(try silence(expected.format))
        let notice = ProcessInfo.processInfo.systemUptime
        #expect(expected.check(expected, samples: sink, since: notice) == .stalled)
    }

    @Test func stopsOnDeviceLossOrFormatChangeEvenWithFreshAudio() throws {
        let expected = try route()
        let sink = try Samples(input: expected.format)
        sink.consume(try silence(expected.format))
        let changes: [(CaptureRoute?, CaptureRoute.Status)] = try [
            (nil, .engineStopped), (route(nil), .deviceChanged), (route(2), .deviceChanged),
            (route(rate: 44_100), .formatChanged), (route(channels: 2), .formatChanged)
        ]
        for (active, reason) in changes {
            #expect(expected.check(active, samples: sink, since: nil) == reason)
            #expect(expected.check(active, samples: sink, since: 0) == reason)
        }
        let unknown = try route(nil)
        #expect(unknown.check(unknown, samples: sink, since: nil) == .deviceChanged)
    }
}
