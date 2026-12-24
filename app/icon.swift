// The room's icon (room/site/apple-touch-icon.png) redrawn at every size a Mac app needs:   swift app/icon.swift DIR.iconset
import AppKit

let dir = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for (name, px) in [16, 32, 128, 256, 512].flatMap({ [("icon_\($0)x\($0)", $0), ("icon_\($0)x\($0)@2x", $0 * 2)] }) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)  // the macOS icon grid
    NSGradient(starting: NSColor(red: 0.18, green: 0.44, blue: 0.86, alpha: 1), ending: NSColor(red: 0.45, green: 0.31, blue: 0.84, alpha: 1))!.draw(in: body, angle: -45)
    for (x, h, a) in [(254.0, 220.0, 0.75), (447.0, 362.0, 0.87), (640.0, 517.0, 1.0)] {
        NSColor(white: 1, alpha: a).setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: 254, width: 130, height: h), xRadius: 60, yRadius: 60).fill()
    }
    NSGraphicsContext.current!.flushGraphics()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
}
