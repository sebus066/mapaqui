import Foundation

/// Format FIT de Garmin : écriture d'un parcours (« course »), lecture d'un parcours ou d'une activité.
enum FIT {
    private static let epoque = 631_065_600.0 // 31 décembre 1989, 0 h UTC
    private static let table: [UInt16] = [0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401, 0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400]

    static func crc(_ d: Data) -> UInt16 {
        var c: UInt16 = 0
        for b in d {
            for q in [b & 15, b >> 4] { c = (c >> 4) ^ table[Int(c & 15)] ^ table[Int(q)] }
        }
        return c
    }

    static func ecrire(_ t: Trace, _ a: Activite, _ allure: Allure) -> Data {
        var d = Data()
        func n<T: FixedWidthInteger>(_ x: T) { withUnsafeBytes(of: x.littleEndian) { d.append(contentsOf: $0) } }
        /// Définition : numéro local, message, champs (numéro, taille, type).
        func def(_ local: UInt8, _ message: UInt16, _ champs: [(UInt8, UInt8, UInt8)]) {
            d.append(contentsOf: [0x40 | local, 0, 0]); n(message); d.append(UInt8(champs.count))
            for c in champs { d.append(contentsOf: [c.0, c.1, c.2]) }
        }
        func demi(_ x: Double) -> Int32 { Int32(clamping: Int64((x * 2_147_483_648 / 180).rounded())) }
        let debut = UInt32(Date().timeIntervalSince1970 - epoque), temps = t.temps(allure), cumul = t.cumul
        let duree = UInt32((temps.last ?? 0).rounded(.up)), den = t.denivele

        def(0, 0, [(0, 1, 0x00), (1, 2, 0x84), (2, 2, 0x84), (3, 4, 0x8C), (4, 4, 0x86)])
        d.append(contentsOf: [0, 6]); n(UInt16(255)); n(UInt16(1)); n(debut); n(debut) // parcours

        var nom = Data()
        for c in t.nom { let o = Data(String(c).utf8); if nom.count + o.count > 47 { break }; nom.append(o) }
        nom.append(Data(count: 48 - nom.count))
        def(1, 31, [(5, 48, 0x07), (4, 1, 0x00), (7, 1, 0x00)])
        d.append(1); d.append(nom); d.append(a.sportFIT); d.append(a.sousSportFIT)

        def(2, 19, [(253, 4, 0x86), (2, 4, 0x86), (3, 4, 0x85), (4, 4, 0x85), (5, 4, 0x85), (6, 4, 0x85), (7, 4, 0x86), (8, 4, 0x86), (9, 4, 0x86), (21, 2, 0x84), (22, 2, 0x84), (254, 2, 0x84), (0, 1, 0x00), (1, 1, 0x00)])
        d.append(2); n(debut + duree); n(debut)
        for p in [t.points.first, t.points.last] { n(demi(p?.lat ?? 0)); n(demi(p?.lon ?? 0)) }
        n(duree * 1000); n(duree * 1000); n(UInt32((cumul.last ?? 0) * 100))
        n(den.map { UInt16(clamping: Int($0.montee)) } ?? 0xFFFF); n(den.map { UInt16(clamping: Int($0.descente)) } ?? 0xFFFF)
        n(UInt16(0)); d.append(contentsOf: [9, 1])

        def(3, 21, [(253, 4, 0x86), (0, 1, 0x00), (1, 1, 0x00), (4, 1, 0x02)])
        d.append(3); n(debut); d.append(contentsOf: [0, 0, 0])
        def(4, 20, [(253, 4, 0x86), (0, 4, 0x85), (1, 4, 0x85), (2, 2, 0x84), (5, 4, 0x86)])
        for (i, p) in t.points.enumerated() {
            d.append(4); n(debut + UInt32(temps[i])); n(demi(p.lat)); n(demi(p.lon))
            n(p.ele.map { UInt16(clamping: Int((($0 + 500) * 5).rounded())) } ?? 0xFFFF); n(UInt32(cumul[i] * 100))
        }
        d.append(3); n(debut + duree); d.append(contentsOf: [0, 4, 0])

        let corps = d
        d = Data([14, 0x20]); n(UInt16(2132)); n(UInt32(corps.count)); d.append(Data(".FIT".utf8)); n(crc(d))
        d.append(corps); n(crc(d))
        return d
    }

    /// Type du fichier (4 : activité, 6 : parcours…), lu dans le premier message. `nil` si ce n'est pas un FIT lisible.
    static func type(_ fichier: Data) -> Int? {
        let b = [UInt8](fichier.prefix(1024))
        guard b.count > 14, b[8..<12].elementsEqual(".FIT".utf8), b[0] >= 12 else { return nil }
        let i = Int(b[0])
        guard i + 6 <= b.count, b[i] & 0xC0 == 0x40, b[i + 3] == 0, b[i + 4] == 0 else { return nil }
        let n = Int(b[i + 5]), dev = b[i] & 0x20 != 0
        var o = i + 6 + 3 * n
        if dev { guard o < b.count else { return nil }; o += 1 + 3 * Int(b[o]) }
        o += 1 // en-tête du message de données
        for k in 0..<n {
            guard i + 6 + 3 * k + 1 < b.count else { return nil }
            if b[i + 6 + 3 * k] == 0 { return o < b.count ? Int(b[o]) : nil }
            o += Int(b[i + 6 + 3 * k + 1])
        }
        return nil
    }

    static func lire(_ fichier: Data, nom defaut: String) throws -> Trace {
        let b = [UInt8](fichier), casse = Souci("Ce fichier FIT est abîmé ou incomplet.")
        var i = Int(b[0]), points: [PointTrace] = [], nom = ""
        func le(_ o: Int, _ n: Int, _ gros: Bool) -> UInt64 { (0..<n).reduce(0) { $0 | UInt64(b[o + $1]) << UInt64(8 * (gros ? n - 1 - $1 : $1)) } }
        guard i >= 12, b.count >= 14 else { throw casse }
        let fin = min(b.count, i + Int(le(4, 4, false)))
        struct Def { var message = 0, gros = false, champs: [(Int, Int)] = [], taille = 0 }
        var defs: [Int: Def] = [:]
        while i < fin {
            let t = b[i]; i += 1
            if t & 0x80 == 0, t & 0x40 != 0 {
                guard i + 5 <= fin else { throw casse }
                var x = Def(); x.gros = b[i + 1] == 1; x.message = Int(le(i + 2, 2, x.gros))
                var n = Int(b[i + 4]); i += 5
                guard i + 3 * n <= fin else { throw casse }
                for k in 0..<n { x.champs.append((Int(b[i + 3 * k]), Int(b[i + 3 * k + 1]))) }
                i += 3 * n
                if t & 0x20 != 0 { // champs ajoutés par des applications : on les saute
                    guard i < fin else { throw casse }
                    n = Int(b[i]); i += 1
                    guard i + 3 * n <= fin else { throw casse }
                    for k in 0..<n { x.champs.append((-1, Int(b[i + 3 * k + 1]))) }
                    i += 3 * n
                }
                x.taille = x.champs.reduce(0) { $0 + $1.1 }
                defs[Int(t & 15)] = x
                continue
            }
            guard let x = defs[Int(t & 0x80 != 0 ? (t >> 5) & 3 : t & 15)], i + x.taille <= fin else { throw casse }
            var o = i, la: Int32?, lo: Int32?, alt: Double?
            for (c, n) in x.champs {
                if x.message == 20 {
                    if c == 0, n == 4 { la = Int32(bitPattern: UInt32(le(o, 4, x.gros))) }
                    if c == 1, n == 4 { lo = Int32(bitPattern: UInt32(le(o, 4, x.gros))) }
                    if c == 2, n == 2, alt == nil { let v = le(o, 2, x.gros); if v != 0xFFFF { alt = Double(v) / 5 - 500 } }
                    if c == 78, n == 4 { let v = le(o, 4, x.gros); if v != 0xFFFF_FFFF { alt = Double(v) / 5 - 500 } }
                }
                if x.message == 31, c == 5 { nom = String(decoding: b[o..<(o + n)].prefix { $0 != 0 }, as: UTF8.self) }
                o += n
            }
            i += x.taille
            if let la, let lo, la != .max, lo != .max { points.append(PointTrace(lat: Double(la) * 180 / 2_147_483_648, lon: Double(lo) * 180 / 2_147_483_648, ele: alt)) }
        }
        guard points.count > 1 else { throw Souci("Ce fichier ne contient aucun tracé.") }
        if points.contains(where: { $0.ele == nil }) { for k in points.indices { points[k].ele = nil } }
        return Trace(nom: nom.isEmpty ? defaut : nom, points: points)
    }
}
