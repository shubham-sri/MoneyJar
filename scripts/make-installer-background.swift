// Draws the picture behind the icons in the DMG window, for normal and Retina screens. Usage: swift make-installer-background.swift <output.tiff>
// The window is 640 x 420 points; scripts/package.sh puts the app at 170, 205 and Applications at 470, 205.
import AppKit

// Taller than the window, so no edge shows if a macOS version has a smaller title bar.
let size = NSSize(width: 640, height: 480)
let pine = NSColor(srgbRed: 0.055, green: 0.231, blue: 0.204, alpha: 1), accent = NSColor(srgbRed: 0.055, green: 0.4, blue: 0.333, alpha: 1)
let page = NSColor(srgbRed: 0.945, green: 0.957, blue: 0.949, alpha: 1), marigold = NSColor(srgbRed: 0.929, green: 0.682, blue: 0.231, alpha: 1)

func write(_ text: String, _ font: NSFont, _ color: NSColor, top: CGFloat) {
    let centred = NSMutableParagraphStyle()
    centred.alignment = .center
    NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: centred]).draw(in: .init(x: 40, y: top, width: size.width - 80, height: 60))
}

func draw(scale: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    let plain = NSGraphicsContext(bitmapImageRep: rep)!, c = plain.cgContext
    c.translateBy(x: 0, y: size.height)
    c.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)

    page.setFill()
    NSRect(origin: .zero, size: size).fill()
    pine.setFill()
    NSRect(x: 0, y: 0, width: size.width, height: 92).fill()
    write("Install MoneyJar", .systemFont(ofSize: 24, weight: .bold), .white, top: 20)
    write("Drag the jar into your Applications folder", .systemFont(ofSize: 13.5), NSColor.white.withAlphaComponent(0.8), top: 53)

    // From the app to the folder.
    let arrow = NSBezierPath()
    arrow.move(to: .init(x: 274, y: 205)); arrow.line(to: .init(x: 364, y: 205))
    arrow.move(to: .init(x: 346, y: 187)); arrow.line(to: .init(x: 364, y: 205)); arrow.line(to: .init(x: 346, y: 223))
    arrow.lineWidth = 6; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
    marigold.setStroke()
    arrow.stroke()

    let note = NSBezierPath(roundedRect: .init(x: 40, y: 322, width: size.width - 80, height: 70), xRadius: 12, yRadius: 12)
    NSColor.white.setFill(); note.fill()
    NSColor(srgbRed: 0.875, green: 0.902, blue: 0.886, alpha: 1).setStroke(); note.stroke()
    write("If macOS blocks it the first time", .systemFont(ofSize: 13, weight: .semibold), accent, top: 335)
    write("Open System Settings, Privacy & Security, and click Open Anyway.", .systemFont(ofSize: 13), NSColor(white: 0.3, alpha: 1), top: 356)
    return rep
}

// One TIFF with both sizes: Finder picks the right one for the screen.
try NSBitmapImageRep.representationOfImageReps(in: [draw(scale: 1), draw(scale: 2)], using: .tiff, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
