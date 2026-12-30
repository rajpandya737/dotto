import AVFoundation
import Darwin
import Testing
@testable import Dotto

private struct Memory {
    let physical: UInt64
    let resident: UInt64
    let peakResident: UInt64
    let heap: Int

    init() {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        precondition(status == KERN_SUCCESS)
        physical = info.phys_footprint
        resident = info.resident_size
        peakResident = info.resident_size_peak
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        heap = stats.size_in_use
    }

    var csv: String { "\(physical),\(resident),\(peakResident),\(heap)" }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DOTTO_TEST_WAV"] != nil))
func warmTranscription() async throws {
    let environment = ProcessInfo.processInfo.environment
    let url = URL(filePath: try #require(environment["DOTTO_TEST_WAV"]))
    let file = try AVAudioFile(forReading: url)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    #expect(file.processingFormat.sampleRate == 16000)
    let values = try #require(buffer.floatChannelData)
    let audio = Array(UnsafeBufferPointer(start: values[0], count: Int(buffer.frameLength)))
    let runs = Int(environment["DOTTO_RUNS"] ?? "") ?? 100
    let speech = Speech()
    print("stage,elapsed_ms,physical_bytes,resident_bytes,peak_resident_bytes,heap_in_use_bytes")
    print("before,0,\(Memory().csv)")
    let start = CACurrentMediaTime()
    try await speech.prepare()
    print("prepared,\(Int((CACurrentMediaTime() - start) * 1000)),\(Memory().csv)")
    let sampler = Task.detached {
        var footprint: UInt64 = 0
        var heap = 0
        while !Task.isCancelled {
            let sample = Memory()
            footprint = max(footprint, sample.physical)
            heap = max(heap, sample.heap)
            try? await Task.sleep(for: .milliseconds(20))
        }
        return (footprint, heap)
    }
    defer { sampler.cancel() }
    var latencies = [Double]()
    for index in 1...runs {
        let clock = CACurrentMediaTime()
        let text = try await speech.recognize(audio)
        let elapsed = (CACurrentMediaTime() - clock) * 1000
        latencies.append(elapsed)
        // Compare in memory. Never put recognized words in test output.
        let matches = text.lowercased().contains("quick brown fox") && text.lowercased().contains("lazy dog")
        #expect(matches)
        print("\(index),\(String(format: "%.2f", elapsed)),\(Memory().csv)")
    }
    sampler.cancel()
    let high = await sampler.value
    try await Task.sleep(for: .seconds(2))
    print("settled,0,\(Memory().csv)")
    latencies.sort()
    print("p50_ms=\(latencies[(runs - 1) / 2]) p95_ms=\(latencies[Int(ceil(Double(runs) * 0.95)) - 1]) sampledPeakPhysical=\(high.0) sampledPeakHeap=\(high.1)")
}
