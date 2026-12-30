import Foundation
import Testing
@testable import Dotto

@Test func harmlessRouteChangesAndBluetoothNegotiation() {
    var health = CaptureHealth(start: 0)
    for ms in [50, 75, 100] {
        #expect(health.check(at: Double(ms) / 1000, connected: true, running: false) == .wait)
    }
    #expect(health.check(at: 0.5, connected: true, running: false) == .restart)
    health.restarted = true
    #expect(health.check(at: 1.2, connected: true, running: true) == .wait)
    health.last = 1.3
    #expect(health.check(at: 1.38, connected: true, running: false) == .wait)
    health.last = 1.41
    #expect(health.check(at: 1.42, connected: true, running: true) == .wait)
    #expect(health.check(at: 1.43, connected: false, running: true) == .fail(.unavailable))
    #expect(health.check(at: 2.41, connected: true, running: true) == .fail(.stalled))
    #expect(health.check(at: 2.41, connected: true, running: false) == .fail(.interrupted))
    #expect(CaptureHealth(start: 3).check(at: 7, connected: true, running: true) == .fail(.stalled))
}

@Test func explicitMissingInputDoesNotFallBack() async {
    let capture = Capture()
    capture.start(uid: "nonexistent-\(UUID().uuidString)") { _ in }
    do {
        _ = try await capture.finish()
        Issue.record("Missing device supplied audio")
    } catch {
        #expect(error as? CaptureFailure == .unavailable)
    }
}

@Test func meterRespondsToSignalAndDecays() {
    let meter = Meter()
    let quiet = [Float](repeating: 0, count: 320)
    let loud = [Float](repeating: 0.35, count: 320)
    meter.update(quiet, count: quiet.count)
    #expect(meter.read() == 0)
    meter.update(loud, count: loud.count)
    #expect(meter.read() > 0.8)
    for _ in 0..<30 { meter.update(quiet, count: quiet.count) }
    #expect(meter.read() < 0.01)
}
