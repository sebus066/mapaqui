import AppKit
// Dessine le logo : relief réel du Canigó (Terrain Tiles) et montre outdoor. swiftc -O logo.swift && ./logo <dossier des tuiles> icone.png
// Écrit aussi logo-clair.png et logo-sombre.png : le logo avec le nom ; et banniere.png.
let dossier = CommandLine.arguments[1], sortie = CommandLine.arguments[2]
let zoom = 13, cote = 6, n = cote * 256
let lat = 42.5190, lon = 2.4567, monde = Double(1 << zoom)
let cx = (lon + 180) / 360 * monde, cy = (1 - asinh(tan(lat * .pi / 180)) / .pi) / 2 * monde
let x0 = Int(cx - Double(cote) / 2 + 0.5), y0 = Int(cy - Double(cote) / 2 + 0.5)

// Altitudes
var alt = [Float](repeating: 0, count: n * n)
for ty in 0..<cote { for tx in 0..<cote {
    let f = "\(dossier)/\(zoom)_\(x0 + tx)_\(y0 + ty).png"
    if !FileManager.default.fileExists(atPath: f) {
        try! Data(contentsOf: URL(string: "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/\(zoom)/\(x0 + tx)/\(y0 + ty).png")!).write(to: URL(fileURLWithPath: f))
    }
    let im = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: f)))!, p = im.bitmapData!, s = im.bitsPerPixel / 8
    for y in 0..<256 { for x in 0..<256 {
        let q = p + y * im.bytesPerRow + x * s
        alt[(ty * 256 + y) * n + tx * 256 + x] = Float(q[0]) * 256 + Float(q[1]) + Float(q[2]) / 256 - 32768
    } }
} }
func flou(_ a: [Float], _ r: Int) -> [Float] {
    var h = a, v = a
    let k = (-r...r).map { exp(-Float($0 * $0) / Float(r * r) * 2) }, t = k.reduce(0, +)
    for y in 0..<n { for x in 0..<n { var s: Float = 0; for i in -r...r { s += k[i + r] * a[y * n + min(n - 1, max(0, x + i))] }; h[y * n + x] = s / t } }
    for y in 0..<n { for x in 0..<n { var s: Float = 0; for i in -r...r { s += k[i + r] * h[min(n - 1, max(0, y + i)) * n + x] }; v[y * n + x] = s / t } }
    return v
}
let doux = flou(alt, 3)
// Le sommet : le point le plus haut près du centre visé.
let ax = Int((cx - Double(x0)) * 256), ay = Int((cy - Double(y0)) * 256)
var sx = ax, sy = ay
for y in ay - 60...ay + 60 { for x in ax - 60...ax + 60 where doux[y * n + x] > doux[sy * n + sx] { sx = x; sy = y } }
func h(_ x: Double, _ y: Double) -> Double {
    let x = min(Double(n - 2), max(0, x)), y = min(Double(n - 2), max(0, y)), i = Int(x), j = Int(y), u = x - Double(i), v = y - Double(j)
    let a = Double(doux[j * n + i]), b = Double(doux[j * n + i + 1]), c = Double(doux[(j + 1) * n + i]), d = Double(doux[(j + 1) * n + i + 1])
    return (a * (1 - u) + b * u) * (1 - v) + (c * (1 - u) + d * u) * v
}

// Carte : couleur, ombrage et courbes calculés pixel par pixel.
let T = 2048
typealias RVB = SIMD3<Double>
func rvb(_ v: Int) -> RVB { RVB(Double(v >> 16 & 255), Double(v >> 8 & 255), Double(v & 255)) / 255 }
/// `L`×`H` pixels, sommet placé en (`u`, `v`), `pxl` pixels d'altitude par pixel d'image.
func carte(vive: Bool, L: Int = T, H: Int = T, u: Double = 1024, v: Double = 1024, pxl: Double = 0.5) -> CGImage {
    let teintes: [(Double, RVB)] = vive
        ? [(900, rvb(0x3F8F4F)), (1700, rvb(0x6DB25A)), (2050, rvb(0xA9CC78)), (2300, rvb(0xE2D492)), (2500, rvb(0xE3BD8A)), (2800, rvb(0xF7EFE6))]
        : [(500, rvb(0x16303A)), (1200, rvb(0x21454C)), (1900, rvb(0x3A616A)), (2400, rvb(0x6C8E96)), (2800, rvb(0xB9CCD0))]
    var o = [UInt8](repeating: 255, count: L * H * 4)
    let m = 40075016.0 * cos(lat * .pi / 180) / monde / 256
    o.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let b = b
        DispatchQueue.concurrentPerform(iterations: H) { j in for i in 0..<L {
            let x = Double(sx) + (Double(i) - u) * pxl, y = Double(sy) + (Double(j) - v) * pxl
            let z = h(x, y), gx = (h(x + 1, y) - h(x - 1, y)) / 2, gy = (h(x, y + 1) - h(x, y - 1)) / 2
            var c = teintes.last!.1
            for k in 1..<teintes.count where z < teintes[k].0 { let w = max(0, (z - teintes[k - 1].0) / (teintes[k].0 - teintes[k - 1].0)); c = teintes[k - 1].1 * (1 - w) + teintes[k].1 * w; break }
            let nx = -gx / m * 1.7, ny = -gy / m * 1.7, l = 1 / (nx * nx + ny * ny + 1).squareRoot()
            let ombre = max(0, (nx * -0.52 + ny * -0.52 + 0.68) * l)
            c *= vive ? 0.42 + 0.86 * ombre : 0.30 + 1.05 * ombre
            let pente = max(0.6, (gx * gx + gy * gy).squareRoot() * pxl)
            func courbe(_ e: Double, _ w: Double) -> Double { let d = abs(z / e - (z / e).rounded()) * e / pente; return min(1, max(0, w - d + 0.5)) }
            let maitre = courbe(200, vive ? 1.9 : 1.6), fin = courbe(50, vive ? 0.9 : 0.7)
            let t = vive ? rvb(0x7A4A1E) : rvb(0xF2C230)
            let a = max(maitre * (vive ? 0.8 : 0.62), fin * (vive ? 0.45 : 0.22))
            c = c * (1 - a) + t * a
            let q = (j * L + i) * 4
            for k in 0..<3 { b[q + k] = UInt8(min(255, max(0, c[k] * 255))) }
        } }
    }
    let ctx = CGContext(data: &o, width: L, height: H, bitsPerComponent: 8, bytesPerRow: L * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    return ctx.makeImage()!
}

// Sentier vraisemblable : le chemin qui évite les pentes, de la vallée au sommet.
func sentier(depuis d: (Int, Int)) -> [CGPoint] {
    let pas = 3, w = n / pas; var cout = [Float](repeating: .infinity, count: w * w), pere = [Int](repeating: -1, count: w * w)
    let but = (sy / pas) * w + sx / pas, dep = ((sy + d.1) / pas) * w + (sx + d.0) / pas
    var seaux: [[Int]] = [[dep]]; cout[dep] = 0; var s = 0
    while s < seaux.count { while let k = seaux[s].popLast() {
        if Int(cout[k]) < s { continue }; if k == but { s = .max - 1; break }
        let x = k % w, y = k / w
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1), (2, 1), (2, -1), (-2, 1), (-2, -1), (1, 2), (1, -2), (-1, 2), (-1, -2)] {
            let a = x + dx, b = y + dy; guard a > 0, b > 0, a < w, b < w else { continue }
            let l = Float(dx * dx + dy * dy).squareRoot(), dz = abs(doux[b * pas * n + a * pas] - doux[y * pas * n + x * pas]) / (l * Float(pas) * 14)
            let c = cout[k] + l * 4 * (1 + 30 * dz * dz), q = b * w + a
            if c < cout[q] { cout[q] = c; pere[q] = k; while seaux.count <= Int(c) { seaux.append([]) }; seaux[Int(c)].append(q) }
        } }; if s >= .max - 1 { break }; s += 1 }
    var r: [CGPoint] = [], k = but
    while k >= 0 { r.append(CGPoint(x: Double(k % w * pas - sx) / 0.5, y: -Double(k / w * pas - sy) / 0.5)); k = pere[k] }
    for _ in 0..<3 { r = r.indices.map { i in i == 0 || i == r.count - 1 ? r[i] : CGPoint(x: (r[i - 1].x + 2 * r[i].x + r[i + 1].x) / 4, y: (r[i - 1].y + 2 * r[i].y + r[i + 1].y) / 4) } }
    return r
}

// Composition, repère 1024.
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
var g = CGContext(data: nil, width: T, height: T, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
g.scaleBy(x: 2, y: 2); g.interpolationQuality = .high
func col(_ v: Int, _ a: Double = 1) -> CGColor { CGColor(srgbRed: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: a) }
func deg(_ c: [CGColor], _ p: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: sRGB, colors: c as CFArray, locations: p)! }
func dans(_ f: () -> Void) { g.saveGState(); f(); g.restoreGState() }
func rond(_ r: CGFloat) -> CGRect { CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r) }
func bloc(_ r: CGRect, _ a: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: a, cornerHeight: a, transform: nil) }
let tout = [CGGradientDrawingOptions.drawsBeforeStartLocation, .drawsAfterEndLocation] as CGGradientDrawingOptions
/// Reflets d'un métal tourné.
func metal(_ clairs: [Int], _ angle: CGFloat) {
    // Dégradé tournant, adouci entre deux teintes, par fins secteurs.
    let k = 1440, m = clairs.count
    g.setShouldAntialias(false)
    for i in 0..<k {
        let p = Double(i) / Double(k) * Double(m), a = Int(p) % m, u = (1 - cos((p - p.rounded(.down)) * .pi)) / 2
        let c = rvb(clairs[a]) * (1 - u) + rvb(clairs[(a + 1) % m]) * u
        let t0 = angle + CGFloat(i) / CGFloat(k) * 2 * .pi, t1 = t0 + 2.2 * .pi / CGFloat(k)
        g.setFillColor(CGColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1))
        g.move(to: .zero); g.addLine(to: CGPoint(x: 900 * cos(t0), y: 900 * sin(t0))); g.addLine(to: CGPoint(x: 900 * cos(t1), y: 900 * sin(t1))); g.fillPath()
    }
    g.setShouldAntialias(true)
}
func montre(_ centre: CGPoint, _ echelle: CGFloat) { dans {
    g.translateBy(x: centre.x, y: centre.y); g.rotate(by: -0.30); g.scaleBy(x: echelle, y: echelle)
    let R: CGFloat = 296
    // Bracelet
    let sangle = CGMutablePath(); for s in [1, -1] as [CGFloat] {
        sangle.move(to: CGPoint(x: -176, y: s * 190)); sangle.addLine(to: CGPoint(x: 176, y: s * 190)); sangle.addLine(to: CGPoint(x: 150, y: s * 760)); sangle.addLine(to: CGPoint(x: -150, y: s * 760)); sangle.closeSubpath()
    }
    dans { g.setShadow(offset: CGSize(width: 10, height: -26), blur: 60, color: col(0, 0.75)); g.addPath(sangle); g.setFillColor(col(0x16191D)); g.fillPath() }
    dans { g.addPath(sangle); g.clip()
        g.drawLinearGradient(deg([col(0x0D0F12), col(0x2D3238), col(0x23272C), col(0x0B0D0F)], [0, 0.22, 0.7, 1]), start: CGPoint(x: -176, y: 0), end: CGPoint(x: 176, y: 0), options: tout)
        for s in [1, -1] as [CGFloat] { for i in 0..<8 {
            let y = s * (376 + CGFloat(i) * 44); g.addPath(bloc(CGRect(x: -88, y: y - 9, width: 176, height: 18), 9)); g.setFillColor(col(0x07080A)); g.fillPath()
            g.setStrokeColor(col(0xFFFFFF, 0.10)); g.setLineWidth(2); g.move(to: CGPoint(x: -80, y: y - 10)); g.addLine(to: CGPoint(x: 80, y: y - 10)); g.strokePath()
        } } }
    // Boutons : trois à gauche, deux à droite
    for a in [150, 180, 210, 30, -30] as [CGFloat] { dans {
        g.rotate(by: a * .pi / 180); let r = CGRect(x: R - 6, y: -31, width: 44, height: 62)
        g.setShadow(offset: CGSize(width: 6, height: -10), blur: 18, color: col(0, 0.7)); g.addPath(bloc(r, 12)); g.setFillColor(col(0x8C9399)); g.fillPath(); g.setShadow(offset: .zero, blur: 0, color: nil)
        g.addPath(bloc(r, 12)); g.clip(); g.drawLinearGradient(deg([col(0x4A5056), col(0xE6EAED), col(0x9AA1A8), col(0x33383D)], [0, 0.3, 0.65, 1]), start: CGPoint(x: 0, y: 31), end: CGPoint(x: 0, y: -31), options: tout)
    } }
    // Cornes et boîtier
    let boite = CGMutablePath(); boite.addPath(bloc(CGRect(x: -196, y: -330, width: 392, height: 660), 44)); 
    dans { g.setShadow(offset: CGSize(width: 14, height: -34), blur: 70, color: col(0, 0.85)); g.addPath(boite); g.addEllipse(in: rond(R + 14)); g.setFillColor(col(0x30353A)); g.fillPath() }
    dans { g.addPath(boite); g.clip(); g.drawLinearGradient(deg([col(0x2A2F34), col(0x747C84), col(0x4A5158), col(0x1D2125)], [0, 0.25, 0.65, 1]), start: CGPoint(x: -196, y: 200), end: CGPoint(x: 196, y: -200), options: tout) }
    dans { g.addEllipse(in: rond(R + 14)); g.clip(); metal([0x3C4248, 0x8A9299, 0x353A40, 0x23272B, 0x5C646B, 0x2A2E33], 0.4) }
    // Lunette brossée
    dans { g.addEllipse(in: rond(R)); g.clip(); metal([0x8E969D, 0xF4F6F7, 0x9AA2A9, 0x5B6269, 0xB9C0C5, 0x6A7178, 0x4B5157, 0xDDE1E4, 0x7D858C], 0.9)
        g.setLineWidth(1); for i in 0..<46 { let r = R - CGFloat(i); g.setStrokeColor(i % 2 == 0 ? col(0xFFFFFF, 0.07) : col(0, 0.09)); g.strokeEllipse(in: rond(r)) } }
    g.setLineWidth(3); g.setStrokeColor(col(0xFFFFFF, 0.55)); g.strokeEllipse(in: rond(R - 2)); g.setStrokeColor(col(0, 0.5)); g.strokeEllipse(in: rond(R + 1))
    // Rehaut noir gradué
    let E: CGFloat = 248
    g.setFillColor(col(0x050607)); g.fillEllipse(in: rond(E))
    for i in 0..<60 { dans { g.rotate(by: CGFloat(i) * .pi / 30); let gros = i % 5 == 0; g.setFillColor(gros ? col(0xF2C230) : col(0xFFFFFF, 0.5)); g.fill(CGRect(x: E - (gros ? 17 : 12), y: gros ? -2.5 : -1, width: gros ? 13 : 8, height: gros ? 5 : 2)) } }
    // Écran : la même carte, au même endroit, en couleurs
    dans { g.addEllipse(in: rond(E - 22)); g.clip()
        g.rotate(by: 0.30); let k: CGFloat = 1.25; g.scaleBy(x: k, y: k)
        g.draw(carte(vive: true), in: CGRect(x: -512, y: -512, width: 1024, height: 1024))
        let trace = CGMutablePath(); trace.addLines(between: sentier(depuis: (-150, 190)).map { CGPoint(x: $0.x / 2, y: $0.y / 2) })
        g.setLineCap(.round); g.setLineJoin(.round)
        for (c, l) in [(col(0xFFFFFF), 15), (col(0xDA121A), 9)] as [(CGColor, CGFloat)] { g.addPath(trace); g.setStrokeColor(c); g.setLineWidth(l); g.strokePath() }
        // Position au sommet
        g.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: col(0, 0.6)); g.setFillColor(col(0xFFFFFF)); g.fillEllipse(in: rond(25)); g.setShadow(offset: .zero, blur: 0, color: nil)
        g.setFillColor(col(0xDA121A)); g.fillEllipse(in: rond(17.5))
    }
    // Ombre intérieure et reflet du verre
    dans { g.addEllipse(in: rond(E - 22)); g.clip()
        g.drawRadialGradient(deg([col(0, 0), col(0, 0.42)], [0.8, 1]), startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: E - 22, options: tout)
        g.rotate(by: 0.30); g.addEllipse(in: CGRect(x: -330, y: 40, width: 560, height: 420)); g.clip()
        g.drawLinearGradient(deg([col(0xFFFFFF, 0.30), col(0xFFFFFF, 0.02)], [0, 1]), start: CGPoint(x: -120, y: 250), end: CGPoint(x: 0, y: 40), options: tout) }
} }
let cadre = bloc(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
dans {
    g.addPath(cadre); g.clip()
    g.draw(carte(vive: false), in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    g.drawRadialGradient(deg([col(0x04090D, 0), col(0x04090D, 0.55)], [0.45, 1]), startCenter: CGPoint(x: 512, y: 540), startRadius: 0, endCenter: CGPoint(x: 512, y: 540), endRadius: 600, options: tout)
    montre(CGPoint(x: 512, y: 512), 0.77)
}
dans { g.addPath(bloc(CGRect(x: 102, y: 102, width: 820, height: 820), 183)); g.setStrokeColor(col(0xFFFFFF, 0.16)); g.setLineWidth(4); g.strokePath() }
let f = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
f.interpolationQuality = .high; f.draw(g.makeImage()!, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
try! NSBitmapImageRep(cgImage: f.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: sortie))

func ecrire(_ c: CGContext, _ f: URL) { try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: f) }
func texte(_ t: String, _ police: NSFont, _ encre: CGColor, _ approche: CGFloat = 0) -> CTLine {
    CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [.font: police, .kern: approche, NSAttributedString.Key(kCTForegroundColorAttributeName as String): encre]))
}
/// « Mapaqui » ; le point du « i » est le repère de la carte.
func nom(_ c: CGContext?, _ x0: CGFloat, _ base: CGFloat, _ corps: CGFloat, _ encre: Int, perce: Int? = nil) -> CGFloat {
    let police = NSFont(name: "AvenirNext-Bold", size: corps)!, k = corps / 330, ligne = texte("Mapaqu\u{0131}", police, col(encre), -7 * k)
    guard let c else { return CTLineGetTypographicBounds(ligne, nil, nil, nil) }
    c.textPosition = CGPoint(x: x0, y: base); CTLineDraw(ligne, c)
    let suites = CTLineGetGlyphRuns(ligne) as! [CTRun]
    var boites = [CGRect](repeating: .zero, count: 7), ids = [CGGlyph](repeating: 0, count: 7)
    CTRunGetGlyphs(suites[0], CFRange(location: 0, length: 7), &ids); CTFontGetBoundingRectsForGlyphs(police, .horizontal, ids, &boites, 7)
    let x = x0 + CTLineGetOffsetForStringIndex(ligne, 6, nil) + boites[6].midX, pointe = base + police.xHeight + 16 * k, y = pointe + 96 * k, trou = CGRect(x: x - 18 * k, y: y - 18 * k, width: 36 * k, height: 36 * k)
    c.move(to: CGPoint(x: x, y: pointe)); c.addArc(center: CGPoint(x: x, y: y), radius: 46 * k, startAngle: .pi + 0.5, endAngle: 2 * .pi - 0.5, clockwise: true); c.closePath()
    c.setFillColor(col(0xDA121A)); c.fillPath()
    if let perce { c.setFillColor(col(perce)); c.fillEllipse(in: trou) } else { c.setBlendMode(.clear); c.fillEllipse(in: trou); c.setBlendMode(.normal) }
    return 0
}
let ou = URL(fileURLWithPath: sortie).deletingLastPathComponent(), icone = g.makeImage()!
for (fichier, encre) in [("logo-clair", 0x14202B), ("logo-sombre", 0xF5F3EE)] {
    let H = 520, L = 600 + Int(nom(nil, 0, 0, 330, encre))
    let c = CGContext(data: nil, width: L, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    let k = 480.0 / 824; c.draw(icone, in: CGRect(x: 20 - 100 * k, y: 20 - 100 * k, width: 1024 * k, height: 1024 * k))
    _ = nom(c, 570, (CGFloat(H) - NSFont(name: "AvenirNext-Bold", size: 330)!.capHeight) / 2 + 14, 330, encre)
    ecrire(c, ou.appendingPathComponent(fichier + ".png"))
}

// Bannière du README : la même carte sur toute la largeur.
do {
    let L = 2560, H = 900, mx = 1930.0, my = 450.0
    g = CGContext(data: nil, width: L, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.interpolationQuality = .high
    let tout = CGRect(x: 0, y: 0, width: L, height: H)
    g.addPath(bloc(tout, 44)); g.clip()
    g.draw(carte(vive: false, L: L, H: H, u: mx, v: my, pxl: 0.38), in: tout)
    g.drawLinearGradient(deg([col(0x071219, 0.93), col(0x071219, 0.80), col(0x071219, 0.05)], [0, 0.42, 0.72]), start: .zero, end: CGPoint(x: L, y: 0), options: [.drawsAfterEndLocation])
    montre(CGPoint(x: mx, y: my), 1.0)
    _ = nom(g, 140, 452, 250, 0xF7F5F0, perce: 0xF7F5F0)
    for (t, taille, encre, y) in [("La carte d’ici, à ton poignet.", 62, 0xF2C230, 318), ("Cartes topo du monde entier pour montres Garmin et GPS vélo.", 40, 0xD5DEE2, 236)] as [(String, CGFloat, Int, CGFloat)] {
        g.textPosition = CGPoint(x: 150, y: y); CTLineDraw(texte(t, NSFont(name: encre == 0xF2C230 ? "AvenirNext-DemiBold" : "AvenirNext-Medium", size: taille)!, col(encre)), g)
    }
    ecrire(g, ou.appendingPathComponent("banniere.png"))
}
print("sommet", doux[sy * n + sx], "m")
