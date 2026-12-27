import AVFoundation
import os

/// A single rolling window from the input render callback. The transcription
/// tap is independent, so a busy display can drop meter frames without losing speech.
final class LiveMeter: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private let capacity = Spectrum.frameCount
    private let buffer: UnsafeMutablePointer<Float>
    private var next = 0
    private var updated: UInt64 = 0
    let sampleRate: Double

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        buffer = .allocate(capacity: capacity)
        buffer.initialize(repeating: 0, count: capacity)
    }

    deinit { buffer.deallocate() }

    // Runs on the audio I/O thread. No waiting, allocations, conversions or UI calls.
    func push(_ source: UnsafePointer<Float>, count: Int) {
        guard count > 0, lock.lockIfAvailable() else { return }
        defer { lock.unlock() }
        let n = min(count, capacity)
        let start = source + (count - n)
        let first = min(n, capacity - next)
        (buffer + next).update(from: start, count: first)
        if first < n { buffer.update(from: start + first, count: n - first) }
        next = (next + n) % capacity
        updated = DispatchTime.now().uptimeNanoseconds
    }

    func read(into samples: inout [Float]) -> Bool {
        guard samples.count == capacity else { return false }
        return samples.withUnsafeMutableBufferPointer { dst in
            lock.lock()
            defer { lock.unlock() }
            guard updated != 0, DispatchTime.now().uptimeNanoseconds - updated < 150_000_000 else {
                return false
            }
            let first = capacity - next
            dst.baseAddress!.update(from: buffer + next, count: first)
            if next > 0 { (dst.baseAddress! + first).update(from: buffer, count: next) }
            return true
        }
    }

    func makeNode() -> AVAudioSinkNode {
        AVAudioSinkNode { [self] _, frames, audio in
            let first = audio.pointee.mBuffers
            if let data = first.mData, first.mNumberChannels == 1 {
                let count = min(Int(frames), Int(first.mDataByteSize) / MemoryLayout<Float>.stride)
                push(data.assumingMemoryBound(to: Float.self), count: count)
            }
            return noErr
        }
    }
}
