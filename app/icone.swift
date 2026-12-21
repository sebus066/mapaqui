import AppKit
// Dessine l'icône de l'application : swift icone.swift <dossier.iconset>
let d = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
for (n, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    func c(_ h: Int) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
    let or = c(0xFCDD09), rouge = c(0xDA121A), nuit = c(0x0F151D), blanc = NSColor.white
    let centre = NSPoint(x: 512, y: 512)
    func disque(_ r: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)) }

    // Fond bleu nuit, montre claire ; l'or et le rouge en petites touches.
    let f = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: c(0x2B3A4D), ending: c(0x131C28))!.draw(in: f, angle: -90)
    NSGraphicsContext.saveGraphicsState(); f.addClip()
    let bracelet = NSBezierPath()
    bracelet.move(to: NSPoint(x: 366, y: 80)); bracelet.line(to: NSPoint(x: 658, y: 80)); bracelet.line(to: NSPoint(x: 700, y: 512))
    bracelet.line(to: NSPoint(x: 658, y: 944)); bracelet.line(to: NSPoint(x: 366, y: 944)); bracelet.line(to: NSPoint(x: 324, y: 512)); bracelet.close()
    c(0x43546A).setFill(); bracelet.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Boîtier et couronne.
    c(0x1E2A39).setFill(); disque(326).fill()
    c(0xF4F1EA).setFill(); NSBezierPath(roundedRect: NSRect(x: 780, y: 468, width: 66, height: 88), xRadius: 20, yRadius: 20).fill()
    disque(302).fill()
    nuit.setFill(); disque(266).fill()

    // La carte : courbes de niveau d'une montagne.
    NSGraphicsContext.saveGraphicsState(); disque(266).addClip()
    let sommet = NSPoint(x: 560, y: 560)
    for i in 1...7 {
        let r = CGFloat(i) * 62 - 6, p = NSBezierPath()
        for a in stride(from: 0.0, to: 360.0, by: 2) {
            let t = CGFloat(a) * .pi / 180, k = CGFloat(i) / 7
            let l = r * (1 + 0.13 * sin(2 * t + 0.6) + 0.07 * k * cos(3 * t - 0.9) + 0.02 * sin(5 * t + 2 * k))
            let q = NSPoint(x: sommet.x + l * cos(t) * 1.05 - CGFloat(i) * 6, y: sommet.y + l * sin(t) - CGFloat(i) * 7)
            a == 0 ? p.move(to: q) : p.line(to: q)
        }
        p.close(); p.lineJoinStyle = .round; p.lineWidth = i % 3 == 0 ? 15 : 9
        or.withAlphaComponent(i % 3 == 0 ? 0.95 : 0.55).setStroke(); p.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()

    // Le repère « aquí ».
    let pointe = NSPoint(x: 512, y: 372), tete = NSPoint(x: 512, y: 566), rayon: CGFloat = 104
    let angle: CGFloat = 28 // tangentes droites jusqu'à la pointe
    let repere = NSBezierPath(); repere.move(to: pointe)
    repere.appendArc(withCenter: tete, radius: rayon, startAngle: 180 + angle, endAngle: 360 - angle, clockwise: true); repere.close()
    repere.lineJoinStyle = .round
    repere.lineWidth = 44; nuit.setStroke(); repere.stroke()
    rouge.setFill(); repere.fill(); repere.lineWidth = 8; rouge.setStroke(); repere.stroke()
    blanc.setFill(); NSBezierPath(ovalIn: NSRect(x: tete.x - 42, y: tete.y - 42, width: 84, height: 84)).fill()
    NSGraphicsContext.restoreGraphicsState()
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(d)/icon_\(n).png"))
}
