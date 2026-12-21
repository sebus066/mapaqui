import Foundation
import CoreGraphics
import ImageIO

/// Courbes de niveau calculées à partir de tuiles d'altitude publiques (Terrain Tiles, AWS).
struct Relief {
    static let z = 12
    var larg = 0, haut = 0, x0 = 0, y0 = 0
    var alt: [Float] = []

    private static func pixel(_ lon: Double, _ lat: Double) -> (Double, Double) {
        let n = Double(1 << z) * 256, r = lat * .pi / 180
        return ((lon + 180) / 360 * n, (1 - log(tan(r) + 1 / cos(r)) / .pi) / 2 * n)
    }

    private func position(_ x: Double, _ y: Double) -> (lon: Double, lat: Double) {
        let n = Double(1 << Self.z) * 256
        let gx = x + Double(x0) + 0.5, gy = y + Double(y0) + 0.5
        return (gx / n * 360 - 180, atan(sinh(.pi * (1 - 2 * gy / n))) * 180 / .pi)
    }

    static func charger(_ zone: Zone, avancement: @escaping @Sendable (Double) -> Void) async throws -> Relief {
        let a = pixel(zone.ouest, zone.nord), b = pixel(zone.est, zone.sud)
        let x0 = Int(a.0) - 2, y0 = Int(a.1) - 2, x1 = Int(b.0) + 2, y1 = Int(b.1) + 2
        var r = Relief()
        r.x0 = x0; r.y0 = y0; r.larg = x1 - x0 + 1; r.haut = y1 - y0 + 1
        r.alt = [Float](repeating: .nan, count: r.larg * r.haut)
        let tuiles = (y0 / 256...y1 / 256).flatMap { ty in (x0 / 256...x1 / 256).map { ($0, ty) } }
        var faits = 0
        for lot in stride(from: 0, to: tuiles.count, by: 4).map({ Array(tuiles[$0..<min($0 + 4, tuiles.count)]) }) {
            try await withThrowingTaskGroup(of: (Int, Int, [UInt8]).self) { g in
                for (tx, ty) in lot { g.addTask { (tx, ty, try await Self.tuile(tx, ty)) } }
                for try await (tx, ty, px) in g {
                    for j in 0..<256 {
                        let gy = ty * 256 + j - y0
                        guard gy >= 0, gy < r.haut else { continue }
                        for i in 0..<256 {
                            let gx = tx * 256 + i - x0
                            guard gx >= 0, gx < r.larg else { continue }
                            let k = (j * 256 + i) * 4
                            r.alt[gy * r.larg + gx] = Float(px[k]) * 256 + Float(px[k + 1]) + Float(px[k + 2]) / 256 - 32768
                        }
                    }
                    faits += 1
                    avancement(Double(faits) / Double(tuiles.count))
                }
            }
        }
        r.adoucir()
        return r
    }

    private static func tuile(_ x: Int, _ y: Int) async throws -> [UInt8] {
        let url = URL(string: "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/\(z)/\(x)/\(y).png")!
        for essai in 0..<3 {
            try Task.checkCancellation()
            if let (d, rep) = try? await URLSession.shared.data(from: url), (rep as? HTTPURLResponse)?.statusCode == 200,
               let src = CGImageSourceCreateWithData(d as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
               img.width == 256, img.height == 256 {
                var px = [UInt8](repeating: 0, count: 256 * 256 * 4)
                // Même espace de couleur que l'image : les octets codent une altitude, ils ne doivent pas être convertis.
                let ok = px.withUnsafeMutableBytes { t -> Bool in
                    guard let c = CGContext(data: t.baseAddress, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 1024,
                                            space: img.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                    c.interpolationQuality = .none
                    c.draw(img, in: CGRect(x: 0, y: 0, width: 256, height: 256))
                    return true
                }
                if ok { return px }
            }
            try await Task.sleep(for: .seconds(essai + 1))
        }
        throw Souci("Le relief n'a pas pu être téléchargé. Réessaie, ou désactive les courbes de niveau.")
    }

    private mutating func adoucir() {
        let s = alt
        for y in 1..<(haut - 1) { for x in 1..<(larg - 1) {
            var t: Float = 0
            for j in -1...1 { for i in -1...1 { t += s[(y + j) * larg + x + i] * Float((2 - abs(i)) * (2 - abs(j))) } }
            alt[y * larg + x] = t / 16
        } }
    }

    /// Méthode des carrés mobiles : segments par cellule, puis chaînage par arête commune.
    func courbes(tous pas: Int, zone: Zone) -> (noeuds: String, chemins: String, nombre: Int) {
        var parNiveau: [Int: [(Int, Int)]] = [:]
        let p = Float(pas)
        for y in 0..<(haut - 1) { for x in 0..<(larg - 1) {
            let k = y * larg + x
            let v = [alt[k], alt[k + 1], alt[k + larg + 1], alt[k + larg]]
            guard let mn = v.min(), let mx = v.max(), !v.contains(where: \.isNaN) else { continue }
            var n = Int((mn / p).rounded(.down))
            while Float(n) * p <= mx {
                defer { n += 1 }
                let s = Float(n) * p + 0.01
                if s <= mn || s > mx || n <= 0 { continue }
                let h = v.map { $0 >= s }
                let aretes = [k * 2, (k + 1) * 2 + 1, (k + larg) * 2, k * 2 + 1] // haut, droite, bas, gauche
                let coupe = (0..<4).filter { h[$0] != h[($0 + 1) % 4] }
                if coupe.count == 2 {
                    parNiveau[n, default: []].append((aretes[coupe[0]], aretes[coupe[1]]))
                } else if coupe.count == 4 {
                    let centre = (v[0] + v[1] + v[2] + v[3]) / 4 >= s
                    let paires = centre == h[0] ? [(0, 1), (2, 3)] : [(3, 0), (1, 2)]
                    for (a, b) in paires { parNiveau[n, default: []].append((aretes[a], aretes[b])) }
                }
            }
        } }

        var noeuds = "", chemins = "", idN = 90_000_000_000, idW = 9_000_000_000, nombre = 0
        let l = Locale(identifier: "en_US_POSIX")
        for (n, segs) in parNiveau.sorted(by: { $0.key < $1.key }) {
            let ele = n * pas, s = Float(ele) + 0.01
            let genre = ele % (pas * 10) == 0 ? "major" : ele % (pas * 5) == 0 ? "medium" : "minor"
            var voisins: [Int: [Int]] = [:]
            for (i, (a, b)) in segs.enumerated() { voisins[a, default: []].append(i); voisins[b, default: []].append(i) }
            var pris = [Bool](repeating: false, count: segs.count)
            func suivre(_ depart: Int) -> [Int] {
                var ligne = [depart], bout = depart
                while let i = voisins[bout]?.first(where: { !pris[$0] }) {
                    pris[i] = true
                    bout = segs[i].0 == bout ? segs[i].1 : segs[i].0
                    ligne.append(bout)
                }
                return ligne
            }
            // Lignes ouvertes d'abord (bord de carte), boucles ensuite.
            let departs = voisins.filter { $0.value.count == 1 }.keys.sorted() + segs.map(\.0)
            for d in departs {
                let ligne = suivre(d)
                if ligne.count < 6 { continue }
                let pts = simplifier(ligne.map { point($0, s) }, 0.12)
                    .map { position($0.0, $0.1) }
                    .map { (lon: min(max($0.lon, zone.ouest), zone.est), lat: min(max($0.lat, zone.sud), zone.nord)) }
                for debut in stride(from: 0, to: pts.count - 1, by: 400) {
                    var refs = ""
                    for q in pts[debut...min(debut + 400, pts.count - 1)] {
                        idN += 1
                        noeuds += String(format: " <node id=\"%lld\" version=\"1\" lat=\"%.6f\" lon=\"%.6f\"/>\n", locale: l, idN, q.lat, q.lon)
                        refs += "<nd ref=\"\(idN)\"/>"
                    }
                    idW += 1; nombre += 1
                    chemins += " <way id=\"\(idW)\" version=\"1\">\(refs)<tag k=\"ele\" v=\"\(ele)\"/><tag k=\"contour\" v=\"elevation\"/><tag k=\"contour_ext\" v=\"elevation_\(genre)\"/></way>\n"
                }
            }
        }
        return (noeuds, chemins, nombre)
    }

    private func point(_ arete: Int, _ s: Float) -> (Double, Double) {
        let k = arete / 2, x = k % larg, y = k / larg
        let a = alt[k], b = arete % 2 == 0 ? alt[k + 1] : alt[k + larg]
        let t = Double((s - a) / (b - a))
        return arete % 2 == 0 ? (Double(x) + t, Double(y)) : (Double(x), Double(y) + t)
    }

    /// Douglas-Peucker, sans récursion.
    private func simplifier(_ p: [(Double, Double)], _ tol: Double) -> [(Double, Double)] {
        var garde = [Bool](repeating: false, count: p.count)
        garde[0] = true; garde[p.count - 1] = true
        var pile = [(0, p.count - 1)]
        while let (a, b) = pile.popLast() {
            if b - a < 2 { continue }
            let dx = p[b].0 - p[a].0, dy = p[b].1 - p[a].1, n = (dx * dx + dy * dy).squareRoot()
            var pire = 0.0, ou = a
            for i in (a + 1)..<b {
                let ex = p[i].0 - p[a].0, ey = p[i].1 - p[a].1
                let d = n < 1e-9 ? (ex * ex + ey * ey).squareRoot() : abs(ex * dy - ey * dx) / n
                if d > pire { pire = d; ou = i }
            }
            if pire > tol { garde[ou] = true; pile.append((a, ou)); pile.append((ou, b)) }
        }
        return p.indices.filter { garde[$0] }.map { p[$0] }
    }
}
