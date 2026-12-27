import AppKit
import QuartzCore

/// A nonactivating panel keeps the original text field focused for the paste.
@MainActor
final class RecordingBubble {
    private static let size = NSSize(width: 224, height: 50)
    private let view = BubbleView(frame: NSRect(origin: .zero, size: size))
    private let panel: NSPanel
    private var sink: Samples?
    private var spectrum: Spectrum?
    private var link: CADisplayLink?
    private var frames = [Float](repeating: 0, count: Spectrum.frameCount)
    private var lastRefresh: CFTimeInterval = 0
    private var released: CFTimeInterval?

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
        view.configure(processing: false)
        lastRefresh = CACurrentMediaTime()
        refresh()
        panel.orderFrontRegardless()
        let clock = view.displayLink(target: self, selector: #selector(refresh))
        clock.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link = clock
        clock.add(to: .main, forMode: .common)
    }

    func release() {
        sink = nil
        released = CACurrentMediaTime()
    }

    func hide() {
        link?.invalidate()
        link = nil
        sink = nil
        spectrum = nil
        released = nil
        panel.orderOut(nil)
    }

    @objc private func refresh() {
        guard let spectrum else { return }
        let now = CACurrentMediaTime()
        let interval = now - lastRefresh
        lastRefresh = now
        // Short utterances often finish before a second status would be readable.
        if let released, now - released > 0.20 {
            view.configure(processing: true)
            link?.invalidate()
            link = nil
            return
        }
        if let meter = sink?.meter, meter.read(into: &frames) {
            spectrum.update(frames, sampleRate: meter.sampleRate, interval: interval)
        } else {
            // Fall back to the recognition buffers on unusual input formats.
            spectrum.update(sink?.recentFrames(count: Spectrum.frameCount) ?? [], interval: interval)
        }
        view.displayLevels(spectrum.bars)
    }
}

/// Keep the capsule and bars in the compositor. Only the geometry and
/// opacity of moving parts change while dictating.
@MainActor
final class BubbleView: NSView {
    private let halo = CALayer()
    private let dot = CALayer()
    private let columns = (0..<Spectrum.barCount).map { _ in CALayer() }
    private let label = NSTextField(labelWithString: "Transcribing…")
    private let width: CGFloat = 3.5
    private var contrast = false
    private(set) var bars = [Float](repeating: 0, count: Spectrum.barCount)
    private(set) var processing = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        guard let base = layer else { return }
        base.cornerRadius = bounds.midY
        for circle in [halo, dot] {
            circle.position = CGPoint(x: 24.5, y: bounds.midY)
            circle.bounds.size = CGSize(width: 11, height: 11)
            circle.cornerRadius = 5.5
            base.addSublayer(circle)
        }
        let step = (bounds.width - 68 - width) / CGFloat(columns.count - 1)
        let coral = NSColor(srgbRed: 1, green: 0.41, blue: 0.43, alpha: 1).cgColor
        for (index, bar) in columns.enumerated() {
            bar.position = CGPoint(x: 48 + width / 2 + CGFloat(index) * step, y: bounds.midY)
            bar.bounds.size = CGSize(width: width, height: width)
            bar.cornerRadius = width / 2
            bar.backgroundColor = coral
            base.addSublayer(bar)
        }
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        label.setFrameOrigin(NSPoint(x: (bounds.midX + 10 - label.frame.midX).rounded(),
                                     y: (bounds.midY - label.frame.midY).rounded()))
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    func configure(processing: Bool) {
        self.processing = processing
        let accessibility = NSWorkspace.shared
        contrast = accessibility.accessibilityDisplayShouldIncreaseContrast
        let opaque = contrast || accessibility.accessibilityDisplayShouldReduceTransparency
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = NSColor(srgbRed: 0.065, green: 0.065, blue: 0.078, alpha: opaque ? 1 : 0.95).cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(contrast ? 0.9 : 0.18).cgColor
        layer?.borderWidth = 1
        let accent = processing ? NSColor.systemBlue : NSColor(srgbRed: 1, green: 0.30, blue: 0.33, alpha: 1)
        dot.backgroundColor = accent.cgColor
        halo.backgroundColor = accent.cgColor
        halo.opacity = 0.18
        halo.setAffineTransform(CGAffineTransform(scaleX: 1.73, y: 1.73))
        for bar in columns {
            bar.isHidden = processing
            bar.bounds.size.height = width
            bar.opacity = contrast ? 1 : 0.46
        }
        label.isHidden = !processing
        CATransaction.commit()
        bars = [Float](repeating: 0, count: columns.count)
        setAccessibilityLabel(processing ? "Transcribing" : "Listening")
    }

    func displayLevels(_ levels: [Float]) {
        guard levels != bars else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let level = levels.max() ?? 0
        let scale = CGFloat(1.73 + 0.36 * level)
        halo.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        halo.opacity = 0.18 + 0.14 * level
        for i in columns.indices where levels[i] != bars[i] {
            columns[i].bounds.size.height = width + 26 * CGFloat(levels[i])
            if !contrast { columns[i].opacity = 0.46 + 0.54 * levels[i] }
        }
        CATransaction.commit()
        bars = levels
    }
}
