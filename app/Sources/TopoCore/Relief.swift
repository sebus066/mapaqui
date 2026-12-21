import Foundation
import CoreGraphics
import ImageIO

struct Courbe {
    let ele: Int, genre: String
    let points: [(lon: Double, lat: Double)]

    static func xml(_ c: [Courbe]) -> (noeuds: String, chemins: String) {
        var noeuds = "", chemins = "", idN = 90_000_000_000
        let l = Locale(identifier: "en_US_POSIX")
        for (i, x) in c.enumerated() {
            var refs = ""
            for q in x.points {
                idN += 1
                noeuds += String(format: " <node id=\"%lld\" version=\"1\" lat=\"%.6f\" lon=\"%.6f\"/>\n", locale: l, idN, q.lat, q.lon)
                refs += "<nd ref=\"\(idN)\"/>"
            }
            chemins += " <way id=\"\(9_000_000_000 + i)\" version=\"1\">\(refs)<tag k=\"ele\" v=\"\(x.ele)\"/><tag k=\"contour\" v=\"elevation\"/><tag k=\"contour_ext\" v=\"elevation_\(x.genre)\"/></way>\n"
        }
        return (noeuds, chemins)
    }
}

/// Courbes de niveau calculées à partir de tuiles d'altitude publiques (Terrain Tiles, AWS).
struct Relief {
    static let z = 12
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = 20
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()
    var larg = 0, haut = 0, x0 = 0, y0 = 0
    var alt: [Float] = []

    private static func pixel(_ lon: Double, _ lat: Double) -> (Double, Double) {
        let n = Double(1 << z) * 256, r = max(-85.05, min(85.05, lat)) * .pi / 180 // limites des tuiles
        return ((lon + 180) / 360 * n, (1 - log(tan(r) + 1 / cos(r)) / .pi) / 2 * n)
    }

    private func position(_ x: Double, _ y: Double) -> (lon: Double, lat: Double) {
        let n = Double(1 << Self.z) * 256
        let gx = x + Double(x0) + 0.5, gy = y + Double(y0) + 0.5
        return (gx / n * 360 - 180, atan(sinh(.pi * (1 - 2 * gy / n))) * 180 / .pi)
    }

    static func charger(_ zone: Zone, cache: URL? = nil, avancement: @escaping @Sendable (Double) -> Void) async throws -> Relief {
        let a = pixel(zone.ouest, zone.nord), b = pixel(zone.est, zone.sud)
        return try await charger(Int(a.0) - 2, Int(a.1) - 2, Int(b.0) + 2, Int(b.1) + 2, cache, avancement)
    }

    /// Altitude du terrain en quelques points, sans charger toute la zone.
    static func altitudes(_ p: [PointTrace]) async throws -> [Double?] {
        let px = p.map { pixel($0.lon, $0.lat) }
        var tuiles: [[Int]: [UInt8]] = [:]
        // Quatre pixels autour de chaque point : ils peuvent tomber sur des tuiles différentes.
        let voulues = Set(px.flatMap { q in [0, 1].flatMap { j in [0, 1].map { i in [(Int((q.0 - 0.5).rounded(.down)) + i) >> 8, (Int((q.1 - 0.5).rounded(.down)) + j) >> 8] } } })
        try await withThrowingTaskGroup(of: ([Int], [UInt8]).self) { g in
            var suite = voulues.makeIterator()
            func lancer() { if let t = suite.next() { g.addTask { (t, try await tuile(t[0] & ((1 << z) - 1), t[1], nil)) } } }
            for _ in 0..<10 { lancer() }
            while let (t, d) = try await g.next() { tuiles[t] = d; lancer() }
        }
        return px.map { q in
            let x = q.0 - 0.5, y = q.1 - 0.5, i0 = Int(x.rounded(.down)), j0 = Int(y.rounded(.down)), fx = x - Double(i0), fy = y - Double(j0)
            var e = 0.0
            for (i, j, w) in [(0, 0, (1 - fx) * (1 - fy)), (1, 0, fx * (1 - fy)), (0, 1, (1 - fx) * fy), (1, 1, fx * fy)] {
                guard let d = tuiles[[(i0 + i) >> 8, (j0 + j) >> 8]], !d.isEmpty else { return nil }
                let k = (((j0 + j) & 255) * 256 + ((i0 + i) & 255)) * 4
                e += w * (Double(d[k]) * 256 + Double(d[k + 1]) + Double(d[k + 2]) / 256 - 32768)
            }
            return e
        }
    }

    /// Grand morceau de carte : calcul bloc par bloc (une tuile de niveau 9, soit 2048 points de côté).
    /// La mémoire reste bornée, et la pleine mer est sautée sans télécharger ses altitudes.
    /// Les blocs hors du pays sont sautés aussi : OpenStreetMap n'y a rien livré.
    static func courbesParBlocs(_ zone: Zone, contours: [[[Double]]], tous pas: Int, tolerance: Double, cache: URL) async throws -> [Courbe] {
        let a = pixel(zone.ouest, zone.nord), b = pixel(zone.est, zone.sud)
        let x0 = Int(a.0), y0 = Int(a.1), x1 = Int(b.0), y1 = Int(b.1), n = 2048
        func coin(_ i: Int, _ j: Int) -> (lon: Double, lat: Double) {
            (Double(i) / 512 * 360 - 180, atan(sinh(.pi * (1 - 2 * Double(j) / 512))) * 180 / .pi)
        }
        let blocs = (y0 / n...y1 / n).flatMap { j in (x0 / n...x1 / n).map { ($0, j) } }.filter { i, j in
            let u = coin(i, j), v = coin(i + 1, j + 1)
            return Zone(ouest: u.lon, sud: v.lat, est: v.lon, nord: u.lat).touche(contours)
        }
        var terre: [(Int, Int)] = []
        for lot in stride(from: 0, to: blocs.count, by: 8).map({ blocs[$0..<min($0 + 8, blocs.count)] }) {
            try await withThrowingTaskGroup(of: (Int, Int, Bool).self) { g in
                for (i, j) in lot { g.addTask {
                    let px = try await tuile(i & 511, j, cache, z: 9)
                    // Rouge × 256 + vert > 32768 : au-dessus du niveau de la mer.
                    return (i, j, stride(from: 0, to: px.count, by: 4).contains { Int(px[$0]) * 256 + Int(px[$0 + 1]) > 32768 })
                } }
                for try await (i, j, t) in g where t { terre.append((i, j)) }
            }
        }
        var sortie: [Courbe] = []
        for (i, j) in terre {
            try Task.checkCancellation()
            // Un point de marge pour l'adoucissement ; deux blocs voisins partagent leur dernière rangée.
            let r = try await charger(max(x0, i * n) - 1, max(y0, j * n) - 1, min(x1, (i + 1) * n - 1) + 2, min(y1, (j + 1) * n - 1) + 2, cache) { _ in }
            sortie += r.courbes(tous: pas, zone: zone, tolerance: tolerance, marge: 1)
        }
        return sortie
    }

    private static func charger(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ cache: URL?, _ avancement: @escaping @Sendable (Double) -> Void) async throws -> Relief {
        var r = Relief()
        r.x0 = x0; r.y0 = y0; r.larg = x1 - x0 + 1; r.haut = y1 - y0 + 1
        r.alt = [Float](repeating: .nan, count: r.larg * r.haut)
        let tuiles = (max(0, y0 >> 8)...min((1 << z) - 1, y1 >> 8)).flatMap { ty in ((x0 >> 8)...(x1 >> 8)).map { ($0, ty) } }
        var faits = 0
        for lot in stride(from: 0, to: tuiles.count, by: 10).map({ Array(tuiles[$0..<min($0 + 10, tuiles.count)]) }) {
            try await withThrowingTaskGroup(of: (Int, Int, [UInt8]).self) { g in
                for (tx, ty) in lot { g.addTask { (tx, ty, try await Self.tuile(tx & ((1 << z) - 1), ty, cache)) } }
                for try await (tx, ty, px) in g {
                    for j in 0..<256 where !px.isEmpty {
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

    private static func tuile(_ x: Int, _ y: Int, _ cache: URL?, z: Int = Self.z) async throws -> [UInt8] {
        let url = URL(string: "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/\(z)/\(x)/\(y).png")!
        let local = cache?.appendingPathComponent("\(z)-\(x)-\(y).png")
        if let local, let d = try? Data(contentsOf: local), let px = pixels(d) { return px }
        for essai in 0..<5 {
            try Task.checkCancellation()
            let rep = try? await session.data(from: url)
            let code = (rep?.1 as? HTTPURLResponse)?.statusCode
            if code == 404 || code == 403 { return [] } // pas d'altitude ici : ni relief, ni erreur
            if code == 200, let d = rep?.0, let px = pixels(d) {
                if let local { try? d.write(to: local, options: .atomic) }
                return px
            }
            try await Task.sleep(for: .seconds(essai * 2 + 1))
        }
        throw Souci("Le relief n'a pas pu être téléchargé. Réessaie, ou désactive les courbes de niveau.")
    }

    private static func pixels(_ d: Data) -> [UInt8]? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
              img.width == 256, img.height == 256 else { return nil }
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
        return ok ? px : nil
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
    func courbes(tous pas: Int, zone: Zone, tolerance: Double = 0.12, marge: Int = 0) -> [Courbe] {
        var parNiveau: [Int: [(Int, Int)]] = [:]
        let p = Float(pas)
        alt.withUnsafeBufferPointer { alt in
            for y in marge..<(haut - 1 - marge) { for x in marge..<(larg - 1 - marge) {
                let k = y * larg + x
                let a = alt[k], b = alt[k + 1], c = alt[k + larg + 1], d = alt[k + larg]
                let mn = min(min(a, b), min(c, d)), mx = max(max(a, b), max(c, d))
                guard (a + b + c + d).isFinite, mx > 0, mx - mn < 5000 else { continue } // écarte la mer et les trous
                var n = max(1, Int((mn / p).rounded(.down)))
                while Float(n) * p <= mx {
                    defer { n += 1 }
                    let s = Float(n) * p + 0.01
                    if s <= mn || s > mx { continue }
                    let ha = a >= s, hb = b >= s, hc = c >= s, hd = d >= s
                    let e = (k * 2, (k + 1) * 2 + 1, (k + larg) * 2, k * 2 + 1) // haut, droite, bas, gauche
                    let t = (ha != hb, hb != hc, hc != hd, hd != ha)
                    if t.0 && t.1 && t.2 && t.3 {
                        let centre = (a + b + c + d) / 4 >= s
                        if centre == ha { parNiveau[n, default: []].append((e.0, e.1)); parNiveau[n]!.append((e.2, e.3)) }
                        else { parNiveau[n, default: []].append((e.3, e.0)); parNiveau[n]!.append((e.1, e.2)) }
                    } else {
                        var un = -1, deux = -1
                        if t.0 { un = e.0 }
                        if t.1 { if un < 0 { un = e.1 } else { deux = e.1 } }
                        if t.2 { if un < 0 { un = e.2 } else { deux = e.2 } }
                        if t.3 { deux = e.3 }
                        parNiveau[n, default: []].append((un, deux))
                    }
                }
            } }
        }

        var sortie: [Courbe] = []
        for (n, segs) in parNiveau {
            let ele = n * pas, s = Float(ele) + 0.01
            let genre = ele % (pas * 10) == 0 ? "major" : ele % (pas * 5) == 0 ? "medium" : "minor"
            // Une arête touche au plus deux segments.
            var voisins: [Int: (Int, Int)] = Dictionary(minimumCapacity: segs.count + 8)
            for (i, (a, b)) in segs.enumerated() {
                voisins[a] = voisins[a].map { ($0.0, i) } ?? (i, -1)
                voisins[b] = voisins[b].map { ($0.0, i) } ?? (i, -1)
            }
            var pris = [Bool](repeating: false, count: segs.count)
            func suivre(_ depart: Int) -> [Int] {
                var ligne = [depart], bout = depart
                while let v = voisins[bout] {
                    let i = !pris[v.0] ? v.0 : v.1 >= 0 && !pris[v.1] ? v.1 : -1
                    if i < 0 { break }
                    pris[i] = true
                    bout = segs[i].0 == bout ? segs[i].1 : segs[i].0
                    ligne.append(bout)
                }
                return ligne
            }
            // Lignes ouvertes d'abord (bord de carte), boucles ensuite.
            for d in voisins.filter({ $0.value.1 < 0 }).keys.sorted() + segs.map(\.0) {
                let ligne = suivre(d)
                // Une petite boucle est du bruit ; un petit bout ouvert se prolonge dans le bloc voisin.
                if ligne.count < (ligne.first == ligne.last ? 6 : 2) { continue }
                let pts = simplifier(ligne.map { point($0, s) }, tolerance).map { q -> (lon: Double, lat: Double) in
                    let g = position(q.0, q.1)
                    return (min(max(g.lon, zone.ouest), zone.est), min(max(g.lat, zone.sud), zone.nord))
                }
                for debut in stride(from: 0, to: pts.count - 1, by: 400) {
                    sortie.append(Courbe(ele: ele, genre: genre, points: Array(pts[debut...min(debut + 400, pts.count - 1)])))
                }
            }
        }
        return sortie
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
