import AppKit
import AVFoundation
import IOKit
import Testing
@testable import Dotto

struct SessionTests {
    @Test func testOnePressOneResult() throws {
        var state = Session()
        #expect(state.release() == nil)
        let idPress = state.press()
        let id = try #require(idPress)
        #expect(state.press() == nil)
        #expect(state.release() == id)
        #expect(state.release() == nil)
        #expect(state.press() == nil)
        #expect(state.beginDecoding(id) == true)
        #expect(state.beginDecoding(id) == false)
        #expect(state.press() == nil)
        #expect(state.finish(id) == true)
        #expect(state.finish(id) == false)
        #expect(state.phase == .idle)
    }

    @Test func testCancelDuringEveryPhaseRejectsLateCallbacks() throws {
        for phase in [Session.Phase.holding, .draining, .decoding] {
            var state = Session()
            let oldPress = state.press()
            let old = try #require(oldPress)
            if phase != .holding { _ = state.release() }
            if phase == .decoding { #expect(state.beginDecoding(old) == true) }
            #expect(state.finish(old) == true)
            let nextPress = state.press()
            let next = try #require(nextPress)
            #expect(next != old)
            #expect(state.release() == next)
            #expect(state.beginDecoding(old) == false)
            #expect(state.beginDecoding(next) == true)
            #expect(state.finish(old) == false)
            #expect(state.finish(next) == true)
        }
    }

    @Test func testTailWaitsForNewSamplesAndStopsAtDeadline() {
        #expect(!(EndOfSpeech.finished(elapsed: 0.05, hasNewAudio: true, rms: 0, peak: 0.5)))
        #expect(!(EndOfSpeech.finished(elapsed: 0.1, hasNewAudio: false, rms: 0, peak: 0.5)))
        #expect((EndOfSpeech.finished(elapsed: 0.1, hasNewAudio: true, rms: 0.001, peak: 0.5)))
        #expect(!(EndOfSpeech.finished(elapsed: 0.1, hasNewAudio: true, rms: 0.2, peak: 0.5)))
        #expect((EndOfSpeech.finished(elapsed: 0.4, hasNewAudio: false, rms: 0.2, peak: 0.5)))
    }

    @Test @MainActor func testRightOptionIndependentOfLeft() {
        let right = CGEventFlags(rawValue: UInt64(NX_DEVICERALTKEYMASK))
        let left = CGEventFlags(rawValue: UInt64(NX_DEVICELALTKEYMASK))
        #expect((Shortcut.rightOptionDown([right, .maskAlternate])))
        #expect((Shortcut.rightOptionDown([left, right, .maskAlternate])))
        #expect(!(Shortcut.rightOptionDown([left, .maskAlternate])))
        #expect(!(Shortcut.rightOptionDown([])))
    }

    @Test @MainActor func testUnverifiedTargetUsesPrivateBoardWithoutPostingKeys() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        #expect(Destination.deliver("fixture", to: nil, board: board) == .copied)
        #expect(board.string(forType: .string) == "fixture")
        #expect(Destination.deliver("", to: nil, board: board) == .unavailable)
        #expect(board.string(forType: .string) == "fixture")
    }

    @Test func testConsecutiveBuffersAndChannelConversion() throws {
        for channels: AVAudioChannelCount in [1,2] {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: channels))
            let sink = try Samples(input: format)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_024))
            buffer.frameLength = 1_024
            for c in 0..<Int(channels) {
                for i in 0..<1_024 { buffer.floatChannelData![c][i] = sin(Float(i) * 0.07) * 0.2 }
            }
            for _ in 0..<48 { sink.consume(buffer) }
            let result = try #require(sink.takeIfFinished(released: 0)).get()
            #expect(((16_300...16_400).contains(result.count)))
            #expect((result.suffix(800).contains { abs($0) > 0.01 }))
            sink.consume(buffer)
            #expect(throws: (any Error).self) { try sink.takeIfFinished(released: 0)?.get() }
        }
    }

    @Test func testShortOrDiscardedCaptureCannotBeDelivered() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let sink = try Samples(input: format)
        let result = try #require(sink.takeIfFinished(released: 0))
        #expect(throws: (any Error).self) { try result.get() }
        sink.discard()
        #expect(throws: (any Error).self) { try sink.takeIfFinished(released: 0)?.get() }
    }
}
