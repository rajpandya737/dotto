import AppKit

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func gradient(_ path: NSBezierPath, _ top: UInt32, _ bottom: UInt32) {
    NSGradient(starting: color(top), ending: color(bottom))!.draw(in: path, angle: -90)
}
func render(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    let scale = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                              xRadius: 194, yRadius: 194)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -14 * scale)
    shadow.shadowBlurRadius = 30 * scale
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.27)
    shadow.set()
    color(0x19191E).setFill()
    plate.fill()
    NSGraphicsContext.restoreGraphicsState()
    gradient(plate, 0x35353C, 0x101015)
    plate.lineWidth = 3
    NSColor.white.withAlphaComponent(0.15).setStroke()
    plate.stroke()
    for side: CGFloat in [-1, 1] {
        for (offset, height) in [(CGFloat(188), CGFloat(364)), (CGFloat(294), CGFloat(166))] {
            let bar = NSBezierPath(roundedRect: NSRect(x: 512 + side * offset - 36, y: 512 - height/2,
                                                        width: 72, height: height),
                                   xRadius: 36, yRadius: 36)
            gradient(bar, 0xFFFFFF, 0xCBCBD1)
        }
    }
    let dot = NSBezierPath(ovalIn: NSRect(x: 399, y: 399, width: 226, height: 226))
    gradient(dot, 0xFF8258, 0xFD343B)
    return bitmap.representation(using: .png, properties: [:])!
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for multiplier in [1,2] {
        let suffix = multiplier == 2 ? "@2x" : ""
        let file = directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try render(size * multiplier).write(to: file)
    }
}
