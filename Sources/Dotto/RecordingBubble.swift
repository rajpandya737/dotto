import AppKit

/// A nonactivating panel keeps the original text field focused for the paste.
@MainActor
final class RecordingBubble {
    private static let size = NSSize(width: 224, height: 50)
    private let view = BubbleView(frame: NSRect(origin: .zero, size: size))
    private let panel: NSPanel
    private var sink: Samples?
    private var spectrum: Spectrum?
    private var timer: Timer?
    private var released: TimeInterval?

    init() {
        panel = NSPanel(contentRect: view.bounds, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.contentView = view
    }

    func listen(to samples: Samples) {
        hide()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: (area.midX - Self.size.width / 2).rounded(), y: area.minY + 84))
        sink = samples
        spectrum = Spectrum()
        view.processing = false
        view.setAccessibilityLabel("Listening")
        refresh()
        panel.orderFrontRegardless()
        let clock = Timer(timeInterval: 1.0 / 30, target: self, selector: #selector(refresh),
                          userInfo: nil, repeats: true)
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    func release() {
        sink = nil
        released = ProcessInfo.processInfo.systemUptime
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        sink = nil
        spectrum = nil
        released = nil
        panel.orderOut(nil)
    }

    @objc private func refresh() {
        guard let spectrum else { return }
        // Short utterances often finish before a second status would be readable.
        if let released, ProcessInfo.processInfo.systemUptime - released > 0.20 {
            view.processing = true
            view.setAccessibilityLabel("Transcribing")
            timer?.invalidate()
            timer = nil
        } else {
            spectrum.update(sink?.recentFrames(count: Spectrum.frameCount) ?? [])
            view.bars = spectrum.bars
        }
        view.needsDisplay = true
    }
}

@MainActor
final class BubbleView: NSView {
    var bars: [Float] = []
    var processing = false

    override func draw(_ dirtyRect: NSRect) {
        let accessibility = NSWorkspace.shared
        let contrast = accessibility.accessibilityDisplayShouldIncreaseContrast
        let opaque = contrast || accessibility.accessibilityDisplayShouldReduceTransparency
        let capsule = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                   xRadius: bounds.midY, yRadius: bounds.midY)
        NSColor(srgbRed: 0.065, green: 0.065, blue: 0.078, alpha: opaque ? 1 : 0.95).setFill()
        capsule.fill()
        NSColor.white.withAlphaComponent(contrast ? 0.9 : 0.18).setStroke()
        capsule.lineWidth = 1
        capsule.stroke()

        let red = NSColor(srgbRed: 1, green: 0.30, blue: 0.33, alpha: 1)
        let accent = processing ? NSColor.systemBlue : red
        let level = processing ? 0 : CGFloat(bars.max() ?? 0)
        let dot = NSRect(x: 19, y: bounds.midY - 5.5, width: 11, height: 11)
        let halo = 4 + level * 2
        accent.withAlphaComponent(0.18 + 0.14 * level).setFill()
        NSBezierPath(ovalIn: dot.insetBy(dx: -halo, dy: -halo)).fill()
        accent.setFill()
        NSBezierPath(ovalIn: dot).fill()

        if processing {
            let text = NSAttributedString(string: "Transcribing…", attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white
            ])
            let size = text.size()
            text.draw(at: NSPoint(x: (bounds.midX + 10 - size.width / 2).rounded(),
                                  y: (bounds.midY - size.height / 2).rounded()))
            return
        }
        let width: CGFloat = 3.5
        let step = (bounds.width - 68 - width) / CGFloat(Spectrum.barCount - 1)
        for (index, value) in bars.enumerated() {
            let activity = CGFloat(value)
            let height = width + 26 * activity
            let rect = NSRect(x: 48 + CGFloat(index) * step, y: bounds.midY - height / 2,
                              width: width, height: height)
            NSColor(srgbRed: 1, green: 0.32 + activity * 0.15, blue: 0.36 + activity * 0.11,
                    alpha: contrast ? 1 : 0.46 + activity * 0.54).setFill()
            NSBezierPath(roundedRect: rect, xRadius: width / 2, yRadius: width / 2).fill()
        }
    }
}
