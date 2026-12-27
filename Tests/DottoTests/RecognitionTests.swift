import AVFoundation
import Foundation
import Testing
@testable import Dotto

struct RecognitionTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DOTTO_TEST_WAV"] != nil))
    func testSyntheticSpeechThroughCaptureAndDecoder() async throws {
        guard let path = ProcessInfo.processInfo.environment["DOTTO_TEST_WAV"] else {
            return
        }
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let sink = try Samples(input: file.processingFormat)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024))
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: 1024)
            sink.consume(buffer)
        }
        let samples = try #require(sink.takeIfFinished(released: 0)).get()
        let engine = Recognizer()
        let load = ContinuousClock.now
        try await engine.prepare()
        print("Model load and warm-up", ContinuousClock.now - load)
        for _ in 1...5 {
            let start = ContinuousClock.now
            let text = try await engine.transcribe(samples)
            print("Synthetic speech decoder time", ContinuousClock.now - start)
            #expect(text.lowercased().filter(\.isLetter) == "thequickbrownfoxjumpsoverthelazydog")
        }
    }
}
