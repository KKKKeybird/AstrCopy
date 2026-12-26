import AppKit

// Vector drawing for a square macOS .icns. All paths use a 1024-unit canvas.
let dest = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

func rgb(_ n: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((n >> 16) & 255) / 255, green: CGFloat((n >> 8) & 255) / 255,
        blue: CGFloat(n & 255) / 255, alpha: alpha)
}

typealias P = NSBezierPath
func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> P {
    P(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}
func grad(_ path: P, _ colors: [UInt32], _ deg: CGFloat = -72) {
    NSGradient(colors: colors.map { rgb($0) })!.draw(in: path, angle: deg)
}
func fill(_ path: P, _ color: UInt32, _ alpha: CGFloat = 1) {
    rgb(color, alpha: alpha).setFill()
    path.fill()
}
func rim(_ path: P, _ width: CGFloat = 5, _ alpha: CGFloat = 0.65) {
    rgb(0xffffff, alpha: alpha).setStroke()
    path.lineWidth = width
    path.stroke()
}
func isolated(_ f: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    f()
    NSGraphicsContext.restoreGraphicsState()
}
func depth(
    _ path: P, _ col: UInt32 = 0x041742, _ blur: CGFloat = 25, _ offset: CGFloat = -15, _ opacity: CGFloat = 0.35
) {
    isolated {
        let s = NSShadow()
        s.shadowColor = rgb(col, alpha: opacity)
        s.shadowBlurRadius = blur
        s.shadowOffset = NSSize(width: 0, height: offset)
        s.set()
        fill(path, col)
    }
}
func star(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> P {
    let s = P()
    s.move(to: pt(x, y + r))
    for j in 0..<4 {
        func p(_ a: CGFloat, _ b: CGFloat) -> NSPoint {
            let u = [a, b, -a, -b][j]
            let v = [b, -a, -b, a][j]
            return pt(x + u * r, y + v * r)
        }
        s.curve(to: p(1, 0), controlPoint1: p(0.15, 0.25), controlPoint2: p(0.25, 0.15))
    }
    s.close()
    s.lineJoinStyle = .round
    return s
}
func tilt(_ p: P, _ angle: CGFloat) {
    let t = AffineTransform(translationByX: 512, byY: 512)
    var c = t
    c.rotate(byDegrees: angle)
    c.translate(x: -512, y: -512)
    p.transform(using: c)
}
func tile(_ colors: [UInt32]) {
    let p = box(100, 100, 824, 824, 188)
    depth(p, 0x0a1944, 26, -13, 0.24)
    grad(p, colors)
    rim(p, 4, 0.42)
}
func draw() {
    tile([0x9fdcff, 0x93cfff, 0x82afff, 0xa090ff])
    let back = box(260, 326, 420, 448, 80)
    tilt(back, 11)
    depth(back, 0x466bcc)
    grad(back, [0xf0fbff, 0xc8edff, 0x86bcff])
    rim(back)
    let front = box(365, 222, 415, 467, 81)
    depth(front, 0x514eae, 34, -15, 0.32)
    grad(front, [0xffffff, 0xffffff, 0xe3e9ff])
    rim(front)
    let arc = P()
    arc.move(to: pt(164, 322))
    arc.curve(to: pt(588, 502), controlPoint1: pt(315, 324), controlPoint2: pt(414, 437))
    arc.curve(to: pt(164, 322), controlPoint1: pt(432, 339), controlPoint2: pt(289, 270))
    arc.close()
    let sparkle = star(591, 506, 153)
    isolated {
        front.addClip()
        grad(arc, [0x36caff, 0x6157fb], 15)
        grad(sparkle, [0x36bdff, 0x5b75ff, 0x975dff])
    }
    isolated {
        let mask = P(rect: NSRect(x: 0, y: 0, width: 1024, height: 1024))
        mask.append(front)
        mask.windingRule = .evenOdd
        mask.addClip()
        grad(arc, [0xffffff, 0xceffff])
    }
}
for size in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let edge = size * factor
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: edge, pixelsHigh: edge, bitsPerSample: 8,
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
