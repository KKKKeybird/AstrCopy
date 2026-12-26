import AppKit

// Vector drawing for a square macOS .icns. All paths use a 1024-unit canvas.
let dest = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

func rgb(_ n: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((n >> 16) & 255) / 255, green: CGFloat((n >> 8) & 255) / 255,
            blue: CGFloat(n & 255) / 255, alpha: alpha)
}

func draw() {
    let background = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                  xRadius: 190, yRadius: 190)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = rgb(0x02295f, alpha: 0.23)
    shadow.shadowBlurRadius = 30
    shadow.shadowOffset = NSSize(width: 0, height: -14)
    shadow.set()
    rgb(0x1365cb).setFill()
    background.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [rgb(0x1fcef5), rgb(0x0074e4), rgb(0x1b42bb)])?.draw(in: background, angle: -72)
    rgb(0xffffff, alpha: 0.36).setStroke()
    background.lineWidth = 4
    background.stroke()

    let back = NSBezierPath(roundedRect: NSRect(x: 244, y: 292, width: 400, height: 488),
                            xRadius: 62, yRadius: 62)
    NSGradient(colors: [rgb(0xccfaff), rgb(0x6acbff)])?.draw(in: back, angle: -90)
    let front = NSBezierPath(roundedRect: NSRect(x: 367, y: 223, width: 420, height: 497),
                             xRadius: 66, yRadius: 66)
    NSGraphicsContext.saveGraphicsState()
    shadow.shadowColor = rgb(0x063580, alpha: 0.32)
    shadow.shadowBlurRadius = 32
    shadow.shadowOffset = NSSize(width: -4, height: -14)
    shadow.set()
    NSColor.white.setFill()
    front.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [rgb(0xffffff), rgb(0xe4f2ff)])?.draw(in: front, angle: -85)
    let mark = NSBezierPath()
    mark.move(to: NSPoint(x: 465, y: 474))
    mark.line(to: NSPoint(x: 543, y: 397))
    mark.line(to: NSPoint(x: 690, y: 552))
    mark.lineCapStyle = .round
    mark.lineJoinStyle = .round
    mark.lineWidth = 63
    rgb(0x0573de).setStroke()
    mark.stroke()
}

for size in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let edge = size * factor
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: edge, pixelsHigh: edge, bitsPerSample: 8,
                                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                    bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(edge) / 1024, y: CGFloat(edge) / 1024)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = factor == 2 ? "@2x" : ""
        let name = "icon_\(size)x\(size)\(suffix).png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: dest.appending(path: name))
    }
}
