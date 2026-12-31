// Draws the app icon. Usage: swift make-icon.swift <output.iconset>, or <output.png> for the iPhone
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let phone = out.pathExtension == "png"
if !phone { try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true) }

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let gc = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = gc
    let c = gc.cgContext
    let s = CGFloat(px) / 1024
    c.scaleBy(x: s, y: s)
    func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }

    // iOS rounds the corners itself and wants the square filled.
    if phone { c.addRect(.init(x: 0, y: 0, width: 1024, height: 1024)) } else {
        c.addPath(CGPath(roundedRect: .init(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil))
    }
    c.setFillColor(rgb(0.05, 0.37, 0.32))
    c.fillPath()

    // Jar box: x 322...702, y 230...740 (origin at the bottom).
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: 312 + x * 400, y: 760 - y * 540) }
    let jar = CGMutablePath()
    jar.move(to: p(0.20, 0.10))
    jar.addLine(to: p(0.20, 0.16))
    jar.addCurve(to: p(0, 0.34), control1: p(0.20, 0.24), control2: p(0, 0.22))
    jar.addLine(to: p(0, 0.86))
    jar.addQuadCurve(to: p(0.16, 1), control: p(0, 1))
    jar.addLine(to: p(0.84, 1))
    jar.addQuadCurve(to: p(1, 0.86), control: p(1, 1))
    jar.addLine(to: p(1, 0.34))
    jar.addCurve(to: p(0.80, 0.16), control1: p(1, 0.22), control2: p(0.80, 0.24))
    jar.addLine(to: p(0.80, 0.10))
    jar.closeSubpath()

    c.addPath(jar); c.setFillColor(rgb(1, 1, 1, 0.16)); c.fillPath()
    c.saveGState()
    c.addPath(jar); c.clip()
    let fill = CGMutablePath()
    fill.move(to: p(0, 0.48))
    fill.addCurve(to: p(1, 0.48), control1: p(0.35, 0.42), control2: p(0.65, 0.54))
    fill.addLine(to: p(1, 1)); fill.addLine(to: p(0, 1)); fill.closeSubpath()
    c.addPath(fill); c.setFillColor(rgb(0.96, 0.70, 0.22)); c.fillPath()
    c.restoreGState()
    c.addPath(jar); c.setStrokeColor(rgb(1, 1, 1)); c.setLineWidth(24); c.setLineJoin(.round); c.strokePath()
    c.addPath(CGPath(roundedRect: .init(x: 372, y: 704, width: 280, height: 66), cornerWidth: 18, cornerHeight: 18, transform: nil))
    c.setFillColor(rgb(1, 1, 1)); c.fillPath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

if phone {
    // Without an alpha channel, which App Store icons can't have.
    let image = NSBitmapImageRep(data: draw(1024))!.cgImage!
    let flat = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    flat.draw(image, in: .init(x: 0, y: 0, width: 1024, height: 1024))
    try NSBitmapImageRep(cgImage: flat.makeImage()!).representation(using: .png, properties: [:])!.write(to: out)
    exit(0)
}
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
