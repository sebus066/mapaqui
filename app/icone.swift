import AppKit
// Dessine l'icône de l'application : swift icone.swift <dossier.iconset>
let d = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
for (n, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    func c(_ h: Int) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
    let f = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: c(0x2E7D5B), ending: c(0x123F33))!.draw(in: f, angle: -90)
    let e = NSRect(x: 222, y: 222, width: 580, height: 580)
    c(0x0C1512).setFill(); NSBezierPath(ovalIn: e.insetBy(dx: -34, dy: -34)).fill()
    let ecran = NSBezierPath(ovalIn: e); c(0xFBF8EF).setFill(); ecran.fill()
    ecran.addClip()
    for i in 0..<7 {
        let k = CGFloat(i) * 62 + 36
        let p = NSBezierPath(ovalIn: NSRect(x: 440 - k * 1.15, y: 560 - k * 0.85, width: k * 2.3, height: k * 1.7))
        p.lineWidth = i % 3 == 2 ? 15 : 8; c(i % 3 == 2 ? 0xB07A3E : 0xD9B48A).setStroke(); p.stroke()
    }
    let s = NSBezierPath(); s.move(to: NSPoint(x: 250, y: 330)); s.curve(to: NSPoint(x: 440, y: 560), controlPoint1: NSPoint(x: 480, y: 300), controlPoint2: NSPoint(x: 300, y: 500))
    s.curve(to: NSPoint(x: 760, y: 640), controlPoint1: NSPoint(x: 580, y: 620), controlPoint2: NSPoint(x: 620, y: 480))
    s.lineWidth = 34; s.lineCapStyle = .round; s.setLineDash([62, 52], count: 2, phase: 0); c(0xD3221F).setStroke(); s.stroke()
    NSGraphicsContext.restoreGraphicsState()
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(d)/icon_\(n).png"))
}
