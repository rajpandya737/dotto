import CoreAudio
import Testing
@testable import Dotto

@Test func echoRequiresTheMatchingBuiltInPair() {
    let mic = "BuiltInMicrophoneDevice"
    let speakers = "BuiltInSpeakerDevice"
    let pair = EchoRoute(input: mic, output: speakers)
    #expect(EchoRoute.eligible(selected: nil, input: mic, output: speakers) == pair)
    #expect(EchoRoute.eligible(selected: mic, input: mic, output: speakers) == pair)
    for other in ["AirPods", "USB", "Virtual", "Headphones", ""] {
        #expect(EchoRoute.eligible(selected: other, input: mic, output: speakers) == nil)
        #expect(EchoRoute.eligible(selected: mic, input: other, output: speakers) == nil)
        #expect(EchoRoute.eligible(selected: nil, input: other, output: speakers) == nil)
        #expect(EchoRoute.eligible(selected: mic, input: mic, output: other) == nil)
    }
    #expect(EchoRoute.eligible(selected: nil, input: nil, output: speakers) == nil)
    #expect(EchoRoute.eligible(selected: mic, input: mic, output: nil) == nil)
}

@Test func rapidRouteRoundTripInvalidatesPreparedAndActiveAudio() {
    let route = RouteGeneration()
    let initial = route.current
    route.invalidate()
    let away = route.current
    route.invalidate()
    #expect(initial != away)
    #expect(route.current != initial)
    #expect(route.current != away)
}

private func feed(_ buffer: EchoBuffer, _ values: [Float], channels: UInt32 = 1, extra: Int = 0, now: Double = 1) {
    var samples = values
    samples.withUnsafeMutableBytes { bytes in
        buffer.receive(AudioBuffer(mNumberChannels: channels, mDataByteSize: UInt32(bytes.count),
                                   mData: bytes.baseAddress), frames: values.count + extra, now: now)
    }
}

@Test func echoHoldsOwnSeparateSamplesAndMeters() throws {
    let firstMeter = Meter()
    let first = EchoBuffer(meter: firstMeter, limit: 4)
    #expect(first.status.first == nil)
    #expect(throws: CaptureFailure.stalled) { try first.result() }
    feed(first, [0.1, -0.25])
    let initial = try #require(first.status.first)
    feed(first, [0.4, 0.5], now: 1.01)
    #expect(initial == 1)
    #expect(first.status.first == initial)
    #expect(first.status.last == 1.01)
    #expect(firstMeter.read() > 0)
    #expect(try first.result() == [0.1, -0.25, 0.4, 0.5])
    let nextMeter = Meter()
    let next = EchoBuffer(meter: nextMeter, limit: 4)
    #expect(nextMeter.read() == -1)
    feed(next, [0, 0])
    #expect(try next.result() == [0, 0])
    #expect(nextMeter.read() == 0)
}

@Test func echoRejectsBadBuffersAndOverrunsWithoutReturningPartialAudio() {
    for malformed in [true, false] {
        let input = EchoBuffer(meter: Meter(), limit: 4)
        feed(input, [1])
        if malformed { feed(input, [0], channels: 2) }
        else { feed(input, [0], extra: 1) }
        #expect(input.status.failure == .invalidFormat)
        #expect(throws: CaptureFailure.invalidFormat) { try input.result() }
    }
    let limited = EchoBuffer(meter: Meter(), limit: 3)
    feed(limited, [0, 0])
    feed(limited, [0, 0])
    feed(limited, [0])
    #expect(limited.status.failure == .limit)
    #expect(throws: CaptureFailure.limit) { try limited.result() }
}
