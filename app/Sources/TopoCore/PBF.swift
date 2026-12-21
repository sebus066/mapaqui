import Foundation

/// Écrit des courbes au format PBF d'OpenStreetMap. Un fichier PBF est une suite de blocs indépendants :
/// ceux-ci s'ajoutent donc simplement à la fin d'un morceau de carte existant.
enum PBF {
    private struct Tampon {
        var d = Data()
        mutating func varint(_ v: UInt64) {
            var v = v
            while v > 127 { d.append(UInt8(v & 127) | 128); v >>= 7 }
            d.append(UInt8(v))
        }
        mutating func signe(_ v: Int64) { varint(UInt64(bitPattern: (v << 1) ^ (v >> 63))) }
        mutating func entier(_ champ: Int, _ v: Int) { varint(UInt64(champ << 3)); varint(UInt64(v)) }
        mutating func octets(_ champ: Int, _ o: Data) { varint(UInt64(champ << 3 | 2)); varint(UInt64(o.count)); d.append(o) }
    }

    static func blocs(_ courbes: [Courbe]) throws -> Data {
        var sortie = Data(), premier: Int64 = 90_000_000_000
        // Tous les points d'abord, puis les lignes : mkgmap lit dans cet ordre.
        var ids = Tampon(), lats = Tampon(), lons = Tampon(), n = 0
        var pId: Int64 = 0, pLat: Int64 = 0, pLon: Int64 = 0, id = premier
        func vider() throws {
            guard n > 0 else { return }
            var dense = Tampon(); dense.octets(1, ids.d); dense.octets(8, lats.d); dense.octets(9, lons.d)
            var groupe = Tampon(); groupe.octets(2, dense.d)
            try sortie.append(bloc([""], groupe.d))
            ids = Tampon(); lats = Tampon(); lons = Tampon(); n = 0; pId = 0; pLat = 0; pLon = 0
        }
        for c in courbes { for q in c.points {
            let la = Int64((q.lat * 1e7).rounded()), lo = Int64((q.lon * 1e7).rounded())
            ids.signe(id - pId); lats.signe(la - pLat); lons.signe(lo - pLon)
            pId = id; pLat = la; pLon = lo; id += 1; n += 1
            if n == 8000 { try vider() }
        } }
        try vider()

        for debut in stride(from: 0, to: courbes.count, by: 2000) {
            var textes = ["", "ele", "contour", "elevation", "contour_ext"], rang: [String: Int] = [:]
            func t(_ s: String) -> UInt64 {
                if let r = rang[s] { return UInt64(r) }
                textes.append(s); rang[s] = textes.count - 1
                return UInt64(textes.count - 1)
            }
            var groupe = Tampon()
            for i in debut..<min(debut + 2000, courbes.count) {
                let c = courbes[i]
                var cles = Tampon(), vals = Tampon(), refs = Tampon(), chemin = Tampon()
                cles.varint(1); vals.varint(t(String(c.ele)))
                cles.varint(2); vals.varint(3)
                cles.varint(4); vals.varint(t("elevation_" + c.genre))
                var avant: Int64 = 0
                for _ in c.points { refs.signe(premier - avant); avant = premier; premier += 1 }
                chemin.entier(1, 9_000_000_000 + i)
                chemin.octets(2, cles.d); chemin.octets(3, vals.d); chemin.octets(8, refs.d)
                groupe.octets(3, chemin.d)
            }
            try sortie.append(bloc(textes, groupe.d))
        }
        return sortie
    }

    private static func bloc(_ textes: [String], _ groupe: Data) throws -> Data {
        var table = Tampon(); for s in textes { table.octets(1, Data(s.utf8)) }
        var primitif = Tampon(); primitif.octets(1, table.d); primitif.octets(2, groupe)
        let brut = primitif.d
        // En-tête zlib + deflate + somme Adler-32.
        var z = Data([0x78, 0x9c]); z.append(try (brut as NSData).compressed(using: .zlib) as Data)
        var a: UInt32 = 1, b: UInt32 = 0
        for o in brut { a = (a + UInt32(o)) % 65521; b = (b + a) % 65521 }
        withUnsafeBytes(of: ((b << 16) | a).bigEndian) { z.append(contentsOf: $0) }
        var blob = Tampon(); blob.entier(2, brut.count); blob.octets(3, z)
        var tete = Tampon(); tete.octets(1, Data("OSMData".utf8)); tete.entier(3, blob.d.count)
        var s = Data(); withUnsafeBytes(of: UInt32(tete.d.count).bigEndian) { s.append(contentsOf: $0) }
        s.append(tete.d); s.append(blob.d)
        return s
    }
}
