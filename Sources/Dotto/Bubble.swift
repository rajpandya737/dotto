import AppKit
import QuartzCore

@MainActor
final class Bubble {
    private let panel: NSPanel
    private let waveform = Waveform(frame: NSRect(x: 0, y: 0, width: 112, height: 38))
    private var timer: Timer?
    private var meter: Meter?

    init() {
        panel = NSPanel(contentRect: waveform.bounds, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.contentView = waveform
        panel.animationBehavior = .none
    }

    func show(_ meter: Meter) {
        hide()
        self.meter = meter
        waveform.reset(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let mouse = NSEvent.mouseLocation
        if let frame = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: round(frame.midX - waveform.bounds.width / 2), y: frame.minY + 36))
        }
        panel.orderFrontRegardless()
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.waveform.step(level: CGFloat(self.meter?.read() ?? 0))
            }
        }
        timer.tolerance = 0.003
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func processing() {
        waveform.processing = true
        if waveform.reduceMotion {
            timer?.invalidate()
            timer = nil
            waveform.step(level: 0)
        }
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        meter = nil
        panel.orderOut(nil)
    }
}

@MainActor
final class Waveform: NSView {
    var processing = false
    var reduceMotion = false
    private var levels = [CGFloat](repeating: 0, count: 17)
    private var blend: CGFloat = 0
    private var frameNumber = 0
    private var ready = false

    func reset(reduceMotion: Bool) {
        processing = false
        ready = false
        self.reduceMotion = reduceMotion
        levels = Array(repeating: 0, count: levels.count)
        frameNumber = 0
        blend = 0
        needsDisplay = true
    }

    func step(level: CGFloat) {
        guard level >= 0 || processing else { return }
        ready = true
        frameNumber += 1
        if processing { blend = reduceMotion ? 1 : min(1, blend + 0.2) }
        if !reduceMotion || frameNumber % 4 == 0 {
            for index in (1..<levels.count).reversed() { levels[index] = levels[index - 1] }
            levels[0] += (level - levels[0]) * (level > levels[0] ? 0.85 : 0.45)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let body = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 18.5, yRadius: 18.5)
        NSColor(srgbRed: 0.075, green: 0.075, blue: 0.09, alpha: 0.97).setFill()
        body.fill()
        NSColor(white: 1, alpha: 0.16).setStroke()
        body.lineWidth = 0.75
        body.stroke()
        let dot = NSBezierPath(ovalIn: NSRect(x: 13.5, y: 15.5, width: 7, height: 7))
        let live = NSColor(srgbRed: 1, green: 0.31 + blend * 0.47, blue: 0.26 + blend * 0.52, alpha: 1)
        (ready ? live : NSColor(white: 0.62, alpha: 1)).setFill()
        dot.fill()
        for i in levels.indices {
            let index = CGFloat(i)
            let envelope = 0.5 + 0.5 * sin(index / 16 * .pi)
            let live = levels[16 - i] * envelope
            let pulse = reduceMotion ? 0 : 0.3 + 0.22 * sin(index * 0.62 - CGFloat(frameNumber) * 0.24)
            let height = 2.6 + 20 * (live * (1 - blend) + pulse * blend)
            let rect = NSRect(x: 28 + index * 4.25, y: bounds.midY - height / 2, width: 2.6, height: height)
            NSColor(white: 1, alpha: 0.5 + 0.48 * envelope).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1.3, yRadius: 1.3).fill()
        }
    }
}
