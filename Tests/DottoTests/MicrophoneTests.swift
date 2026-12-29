import AVFoundation
import Testing
@testable import Dotto

struct MicrophoneTests {
    private func format(rate: Double = 48_000, channels: AVAudioChannelCount = 1) throws -> AVAudioFormat {
        try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
    }

    // More than the minimum duration, so even a silent recording would be deliverable.
    private func feed(_ monitor: CaptureMonitor) throws {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format(), frameCapacity: 1024))
        buffer.frameLength = 1024
        let channel = try #require(buffer.floatChannelData?[0])
        channel.update(repeating: 0, count: 1024)
        for _ in 0..<16 { monitor.samples.consume(buffer) }
    }

    @Test func startupNoticeKeepsRecordingFromTheSameMic() throws {
        var failures: [CaptureMonitor.Failure] = []
        let monitor = try CaptureMonitor(uid: "internal", format: format()) { failures.append($0) }
        monitor.checkRoute(uid: "internal", format: try format())
        try feed(monitor)
        monitor.checkProgress(running: true, since: 0)
        monitor.checkRoute(uid: "internal", format: try format())
        let samples = try #require(monitor.samples.takeIfFinished(released: 0)).get()
        #expect(samples.count >= 4_000)
        #expect(failures.isEmpty)
    }

    @Test func failureDiscardsAudioAndReportsOnlyOnce() throws {
        let cases: [(CaptureMonitor.Failure, (CaptureMonitor) throws -> Void)] = [
            (.engineStopped, { $0.checkProgress(running: false, since: 0) }),
            (.stalled, { $0.checkProgress(running: true, since: ProcessInfo.processInfo.systemUptime) }),
            (.deviceChanged, { $0.checkRoute(uid: nil, format: try format()) }),
            (.deviceChanged, { $0.checkRoute(uid: "replacement", format: try format()) }),
            (.formatChanged, { $0.checkRoute(uid: "internal", format: try format(rate: 44_100)) }),
            (.formatChanged, { $0.checkRoute(uid: "internal", format: try format(channels: 2)) })
        ]
        for (expected, interrupt) in cases {
            var failures: [CaptureMonitor.Failure] = []
            let monitor = try CaptureMonitor(uid: "internal", format: format()) { failures.append($0) }
            try feed(monitor)
            monitor.checkProgress(running: true, since: 0)
            try interrupt(monitor)
            #expect(failures == [expected])
            monitor.checkProgress(running: false, since: 0)
            #expect(failures == [expected])
            #expect(throws: MicError.interrupted) { try monitor.samples.takeIfFinished(released: 0)?.get() }
        }
    }

    @Test func unknownDevicesAreNeverAssumedToMatch() throws {
        var failures: [CaptureMonitor.Failure] = []
        let monitor = try CaptureMonitor(uid: nil, format: format()) { failures.append($0) }
        monitor.checkRoute(uid: nil, format: try format())
        #expect(failures == [.deviceChanged])
    }

    @Test func tapStalledBeforeKeyUpCannotReturnPartialAudio() throws {
        let monitor = try CaptureMonitor(uid: "internal", format: format()) { _ in }
        try feed(monitor)
        let released = ProcessInfo.processInfo.systemUptime
        Thread.sleep(forTimeInterval: 0.41)
        let result = try #require(monitor.samples.takeIfFinished(released: released))
        #expect(throws: MicError.interrupted) { try result.get() }
    }
}
