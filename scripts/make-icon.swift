import AppKit

let out = CommandLine.arguments[1]

func png(size: Int) -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("bitmap")
    }
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(size)
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: s, height: s).fill()

    let bg = NSBezierPath(roundedRect: NSRect(x: s * 0.08, y: s * 0.08, width: s * 0.84, height: s * 0.84), xRadius: s * 0.2, yRadius: s * 0.2)
    NSColor(calibratedRed: 0.0, green: 0.45, blue: 0.95, alpha: 1).setFill()
    bg.fill()

    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: s * 0.30, y: s * 0.22, width: s * 0.055, height: s * 0.56), xRadius: s * 0.02, yRadius: s * 0.02).fill()
    let flag = NSBezierPath()
    flag.move(to: NSPoint(x: s * 0.355, y: s * 0.74))
    flag.line(to: NSPoint(x: s * 0.76, y: s * 0.63))
    flag.line(to: NSPoint(x: s * 0.355, y: s * 0.50))
    flag.close()
    flag.fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let names: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]

for (size, name) in names {
    let url = URL(fileURLWithPath: out).appendingPathComponent(name)
    try png(size: size).write(to: url)
}
