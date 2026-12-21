import Foundation

/// Calcule un itinéraire sur les chemins d'OpenStreetMap. Tout se passe sur le Mac ; seuls les chemins du secteur sont téléchargés, une fois.
public actor Chemins {
    struct Voie: Codable, Sendable { let id: Int64, noeuds: [Int64], c: Couts } // coût 0 : interdit
    struct Secteur: Codable, Sendable { var voies: [Voie] = [], lieux: [Int64: PointTrace] = [:] }
    private struct Case: Hashable { let x, y: Int }
    private static let pas = 0.04, maximum = 20
    private var secteurs: [Case: Secteur] = [:]

    /// Secteurs déjà lus, gardés un mois sur le disque : redessiner au même endroit ne redemande rien à OpenStreetMap.
    private let cache: URL?
    public init(cache: URL? = nil) { self.cache = cache.map { $0.appendingPathComponent("chemins-1") } }

    private func fichier(_ c: Case) -> URL? { cache?.appendingPathComponent("\(c.x)_\(c.y).json") }
    private func relire(_ c: Case) -> Secteur? {
        guard let f = fichier(c), let a = try? FileManager.default.attributesOfItem(atPath: f.path), let d = a[.modificationDate] as? Date,
              Date().timeIntervalSince(d) < 30 * 86_400, let s = try? Data(contentsOf: f) else { return nil }
        return try? JSONDecoder().decode(Secteur.self, from: s)
    }
    private func ranger(_ s: Secteur, _ c: Case) {
        guard let f = fichier(c) else { return }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(s).write(to: f, options: .atomic)
    }

    /// `nil` si aucun chemin ne relie les deux points. `eviter` : tracé déjà parcouru, repris seulement faute de mieux.
    public func relier(_ a: PointTrace, _ b: PointTrace, _ act: Activite, eviter: [PointTrace] = [], accroche: Double = 300) async throws -> [PointTrace]? {
        let cases = Self.cases(a, b)
        guard cases.count <= Self.maximum else { throw Souci("Ces deux points sont trop éloignés pour suivre les chemins d'un coup. Ajoute un point intermédiaire, ou passe en ligne droite.") }
        for c in cases where secteurs[c] == nil { secteurs[c] = relire(c) }
        let manquantes = cases.filter { secteurs[$0] == nil }
        try await withThrowingTaskGroup(of: (Case, Secteur).self) { g in
            // Deux demandes à la fois au plus, par respect pour le serveur d'OpenStreetMap.
            var suite = manquantes.makeIterator()
            func lancer() {
                guard let c = suite.next() else { return }
                let p = Self.pas, zone = Zone(ouest: Double(c.x) * p, sud: Double(c.y) * p, est: Double(c.x + 1) * p, nord: Double(c.y + 1) * p)
                g.addTask { (c, Self.analyser(try await DonneesOSM().telecharger(zone) { _ in })) }
            }
            lancer(); lancer()
            while let (c, s) = try await g.next() { secteurs[c] = s; ranger(s, c); lancer() }
        }
        if secteurs.count > 150 { for c in secteurs.keys where !cases.contains(c) { secteurs[c] = nil } }
        return Self.chercher(a, b, act, cases.compactMap { secteurs[$0] }, eviter, accroche: accroche)
    }

    /// Boucle d'environ `distance` mètres qui part de `s` vers `cap` (degrés, 0 pour le nord) et y revient.
    /// Les étapes sont posées sur un cercle qui passe par le départ, puis reliées par les chemins ; le cercle est ajusté une fois si la longueur ne va pas.
    public func boucle(depuis s: PointTrace, distance d: Double, cap: Double, _ act: Activite) async throws -> (etapes: [PointTrace], troncons: [[PointTrace]])? {
        var rayon = d / 1.3 / (2 * .pi), essais: [(r: Double, l: Double)] = []
        var meilleure: (etapes: [PointTrace], troncons: [[PointTrace]], l: Double)?
        var decale = 0.0
        for _ in 0..<6 {
            guard let (e, t) = try await cercle(s, rayon, cap + decale, act) else { break }
            let l = Trace(nom: "", points: TraceGardee.points(t)).distance; if ProcessInfo.processInfo.environment["TOPO_DEBUG"] != nil { print("essai", Int(rayon), Int(l)) }
            if meilleure == nil || abs(l - d) < abs(meilleure!.l - d) { meilleure = (e, t, l) }
            if abs(l - d) < d * 0.1 || l < 1 { break }
            // La longueur ne suit pas le rayon de façon régulière : on vise entre les deux meilleurs essais.
            essais.append((rayon, l)); essais.sort { abs($0.l - d) < abs($1.l - d) }
            if essais.count >= 2, essais[0].l != essais[1].l, (essais[0].l - d) * (essais[1].l - d) < 0 {
                let (u, v) = (essais[0], essais[1])
                rayon = u.r + (d - u.l) * (v.r - u.r) / (v.l - u.l)
            } else { rayon = essais[0].r * d / essais[0].l }
            // Déjà essayé : les mêmes chemins reviendraient, on tourne un peu le cercle.
            if essais.contains(where: { abs($0.r - rayon) < rayon * 0.02 }) { decale = decale <= 0 ? 12 - decale : -decale }
        }
        return meilleure.map { ($0.etapes, $0.troncons) }
    }

    private func cercle(_ s: PointTrace, _ rayon: Double, _ cap: Double, _ act: Activite) async throws -> ([PointTrace], [[PointTrace]])? {
        let n = max(4, Int((2 * .pi * rayon / 2500).rounded(.up))), centre = Self.vers(s, cap, rayon)
        let sommets = (1..<n).map { Self.vers(centre, cap + 180 + Double($0) * 360 / Double(n), rayon) }
        var etapes = [s], troncons: [[PointTrace]] = [], deja: [PointTrace] = []
        for p in sommets + [s] {
            try Task.checkCancellation()
            let retour = troncons.count >= 1 && p == s, but = retour ? etapes[0] : p
            guard let t = try await relierLoin(etapes.last!, but, act, eviter: deja) else {
                if retour { return nil }
                continue // sommet dans un lac ou un terrain privé : on passe au suivant
            }
            troncons.append(t); etapes.append(t.last!); deja += t
            if troncons.count == 1 { etapes[0] = t[0] }
        }
        guard troncons.count >= 2 else { return nil }
        // Un sommet au bout d'une impasse ferait faire un aller-retour : on coupe avant.
        for i in 0..<troncons.count - 1 {
            while troncons[i].count > 2, troncons[i + 1].count > 2, troncons[i][troncons[i].count - 2] == troncons[i + 1][1] { troncons[i].removeLast(); troncons[i + 1].removeFirst() }
            etapes[i + 1] = troncons[i].last!
        }
        return (etapes, troncons)
    }

    /// Point situé à `metres` de `p`, dans la direction `cap`.
    static func vers(_ p: PointTrace, _ cap: Double, _ metres: Double) -> PointTrace {
        let r = cap * .pi / 180
        return PointTrace(lat: p.lat + metres * cos(r) / 111_195, lon: p.lon + metres * sin(r) / (111_320 * cos(p.lat * .pi / 180)))
    }

    /// Morceaux de carte à télécharger pour relier deux points.
    private static func cases(_ a: PointTrace, _ b: PointTrace) -> [Case] {
        let m = max(0.006, 0.25 * max(abs(a.lat - b.lat), abs(a.lon - b.lon)))
        let z = Zone(ouest: min(a.lon, b.lon) - m, sud: min(a.lat, b.lat) - m, est: max(a.lon, b.lon) + m, nord: max(a.lat, b.lat) + m)
        func k(_ v: Double) -> Int { Int((v / pas).rounded(.down)) }
        return (k(z.sud)...k(z.nord)).flatMap { y in (k(z.ouest)...k(z.est)).map { Case(x: $0, y: y) } }
    }
    /// Comme `relier`, en passant par le milieu quand les deux points sont trop loin pour un seul calcul.
    private func relierLoin(_ a: PointTrace, _ b: PointTrace, _ act: Activite, eviter: [PointTrace]) async throws -> [PointTrace]? {
        guard Self.cases(a, b).count > Self.maximum else {
            // Un sommet loin de tout chemin se pose sur le plus proche, jusqu'à 1,5 km.
            if let r = try await relier(a, b, act, eviter: eviter) { return r }
            return try await relier(a, b, act, eviter: eviter, accroche: 1500)
        }
        let m = PointTrace(lat: (a.lat + b.lat) / 2, lon: (a.lon + b.lon) / 2)
        guard let u = try await relierLoin(a, m, act, eviter: eviter), let v = try await relierLoin(u.last!, b, act, eviter: eviter + u) else { return nil }
        return u + v.dropFirst()
    }

    // MARK: Lecture

    static func analyser(_ morceaux: [Data]) -> Secteur {
        var s = Secteur(), tous: [Int64: PointTrace] = [:]
        func attribut(_ l: Substring, _ n: String) -> Substring? {
            guard let d = l.range(of: " \(n)=\"") else { return nil }
            return l[d.upperBound...].prefix { $0 != "\"" }
        }
        for m in morceaux {
            var id: Int64?, refs: [Int64] = [], tags: [String: String] = [:]
            for brut in m.split(separator: 10) {
                // Les bâtiments et le reste ne nous intéressent pas : on trie d'abord sur les octets.
                guard brut.count > 6, let i = brut.firstIndex(where: { $0 != 32 }), brut[i] == 60, i + 2 < brut.endIndex else { continue }
                let c1 = brut[i + 1], c2 = brut[i + 2]
                if c1 == 110, c2 == 111 { // <node
                    let l = Substring(decoding: brut, as: UTF8.self)
                    if let n = attribut(l, "id").flatMap({ Int64($0) }), let la = attribut(l, "lat").flatMap({ Double($0) }), let lo = attribut(l, "lon").flatMap({ Double($0) }) { tous[n] = PointTrace(lat: la, lon: lo) }
                } else if c1 == 119 { // <way
                    id = attribut(Substring(decoding: brut, as: UTF8.self), "id").flatMap { Int64($0) }; refs = []; tags = [:]
                } else if id != nil, c1 == 110, c2 == 100 { // <nd
                    if let r = attribut(Substring(decoding: brut, as: UTF8.self), "ref").flatMap({ Int64($0) }) { refs.append(r) }
                } else if id != nil, c1 == 116 { // <tag
                    let l = Substring(decoding: brut, as: UTF8.self)
                    if let k = attribut(l, "k"), let v = attribut(l, "v") { tags[String(k)] = String(v) }
                } else if let w = id, c1 == 47, c2 == 119 { // </way>
                    let c = couts(tags)
                    if c.pied > 0 || c.route > 0 || c.vtt > 0, refs.count > 1 { s.voies.append(Voie(id: w, noeuds: refs, c: c)) }
                    id = nil
                }
            }
        }
        for v in s.voies { for n in v.noeuds { if let p = tous[n] { s.lieux[n] = p } } }
        return s
    }

    struct Couts: Codable { var pied = 0.0, route = 0.0, vtt = 0.0, sens = 0 }

    /// Coût par mètre, 1 pour un chemin idéal, plus pour ce qu'on préfère éviter, 0 si c'est interdit.
    /// Vélo de route : bitume et voies cyclables. VTT : pistes et sentiers d'abord, routes pour les relier.
    static func couts(_ t: [String: String]) -> Couts {
        guard let h = t["highway"], t["area"] != "yes", t["motorroad"] != "yes" else { return Couts() }
        var c = Couts()
        switch h {
        case "path": (c.pied, c.route, c.vtt) = (1, 1.3, 1)
        case "track": (c.pied, c.route, c.vtt) = (1, 1.2, 1)
        case "bridleway": (c.pied, c.route, c.vtt) = (1, 0, 1.1)
        case "footway": (c.pied, c.route, c.vtt) = (1, 0, 1.8)
        case "pedestrian": (c.pied, c.route, c.vtt) = (1.05, 2, 1.8)
        case "steps": (c.pied, c.route, c.vtt) = (1.1, 0, 0)
        case "cycleway": (c.pied, c.route, c.vtt) = (1.15, 1, 1.2)
        case "living_street", "residential", "road": (c.pied, c.route, c.vtt) = (1.15, 1.1, 1.35)
        case "service": (c.pied, c.route, c.vtt) = (1.15, 1.3, 1.35)
        case "unclassified": (c.pied, c.route, c.vtt) = (1.25, 1, 1.4)
        case "tertiary", "tertiary_link": (c.pied, c.route, c.vtt) = (1.5, 1, 1.7)
        case "secondary", "secondary_link": (c.pied, c.route, c.vtt) = (2.2, 1.15, 2.5)
        case "primary", "primary_link": (c.pied, c.route, c.vtt) = (3.5, 1.8, 4)
        case "trunk", "trunk_link": (c.pied, c.route, c.vtt) = (6, 5, 8)
        default: return c // autoroutes, chantiers, projets, via ferrata…
        }
        let non: Set = ["no", "private", "use_sidepath"], oui: Set = ["yes", "designated", "permissive", "destination"]
        if let a = t["access"], non.contains(a) { c.pied = 0; c.route = 0; c.vtt = 0 }
        func droit(_ cle: String, _ v: inout Double, _ defaut: Double) {
            guard let a = t[cle] else { return }
            if non.contains(a) { v = 0 } else if oui.contains(a), v == 0 { v = defaut }
        }
        droit("foot", &c.pied, 1.2)
        if h != "steps" { droit("bicycle", &c.route, 1.6); droit("bicycle", &c.vtt, 1.3) }

        // Revêtement : décisif pour un vélo de route. Sans indication, un chemin ou une piste est supposé non goudronné.
        let sol = t["surface"] ?? "", chemin = ["path", "track", "bridleway"].contains(h), cyclable = h == "cycleway" || t["bicycle"] == "designated"
        let bitume = ["asphalt", "paved", "chipseal", "concrete", "paving_stones", "metal", "wood"].contains(sol) || sol.hasPrefix("concrete:") || (sol.isEmpty && (t["tracktype"] == "grade1" || !chemin))
        if !bitume, c.route > 0 {
            if ["compacted", "fine_gravel", "sett", "cobblestone", "unhewn_cobblestone"].contains(sol) { c.route *= cyclable ? 1.5 : 2.5 } // voies vertes stabilisées, pavés
            else if sol.isEmpty, cyclable { c.route *= 2 }
            else { c.route = 0 }
        }
        // Passages alpins difficiles : seulement s'il n'y a pas d'autre solution.
        if let s = t["sac_scale"] {
            c.route = 0
            if s == "alpine_hiking" { c.pied *= 2; c.vtt *= 6 } else if s.hasSuffix("_alpine_hiking") { c.pied *= 4; c.vtt = 0 }
            else if s == "demanding_mountain_hiking" { c.vtt *= 4 } else if s == "mountain_hiking" { c.vtt *= 1.3 }
        }
        if let m = t["mtb:scale"]?.first?.wholeNumberValue, m >= 3 { c.vtt *= m == 3 ? 1.5 : 4 }
        if ["1", "true", "yes"].contains(t["oneway"]) { c.sens = 1 } else if t["oneway"] == "-1" { c.sens = -1 } else if t["junction"] == "roundabout" { c.sens = 1 }
        if t["oneway:bicycle"] == "no" || (t["cycleway"] ?? "").hasPrefix("opposite") { c.sens = 0 }
        return c
    }

    // MARK: Recherche

    /// A* sur le graphe des chemins, d'un point posé sur le chemin le plus proche à un autre.
    static func chercher(_ a: PointTrace, _ b: PointTrace, _ act: Activite, _ secteurs: [Secteur], _ eviter: [PointTrace] = [], accroche: Double = 300) -> [PointTrace]? {
        func cle(_ p: PointTrace) -> [Int] { [Int((p.lat * 1e6).rounded()), Int((p.lon * 1e6).rounded())] }
        let deja = Set(eviter.map(cle))
        var numero: [Int64: Int] = [:], lieux: [PointTrace] = [], suite: [[(Int, Double)]] = [], vues = Set<Int64>()
        var segments: [(Int, Int, Double, Int)] = []
        func sommet(_ id: Int64, _ s: Secteur) -> Int? {
            if let i = numero[id] { return i }
            guard let p = s.lieux[id] else { return nil }
            numero[id] = lieux.count; lieux.append(p); suite.append([]); return lieux.count - 1
        }
        for s in secteurs { for v in s.voies where vues.insert(v.id).inserted {
            let c = act == .pied ? v.c.pied : act == .route ? v.c.route : v.c.vtt, sens = act == .pied ? 0 : v.c.sens
            guard c > 0 else { continue }
            var avant: Int?
            for id in v.noeuds {
                let i = sommet(id, s)
                if let i, let j = avant, i != j {
                    let d = lieux[i].distance(lieux[j]) * c * (!deja.isEmpty && deja.contains(cle(lieux[i])) && deja.contains(cle(lieux[j])) ? 4 : 1)
                    if sens >= 0 { suite[j].append((i, d)) }
                    if sens <= 0 { suite[i].append((j, d)) }
                    segments.append((j, i, c, sens))
                }
                avant = i
            }
        } }
        guard !segments.isEmpty else { return nil }

        // Groupes de chemins reliés entre eux : évite de s'accrocher à un bout de sentier isolé.
        var pere = Array(lieux.indices)
        func racine(_ i: Int) -> Int { var i = i; while pere[i] != i { pere[i] = pere[pere[i]]; i = pere[i] }; return i }
        for s in segments { let x = racine(s.0), y = racine(s.1); if x != y { pere[x] = y } }

        typealias Accroche = (p: PointTrace, s: Int, d: Double)
        func accroches(_ q: PointTrace) -> [Int: Accroche] { // la meilleure par groupe, à `accroche` mètres au plus (300 m d'habitude)
            var r: [Int: Accroche] = [:]
            let kx = 111_320 * cos(q.lat * .pi / 180), ky = 111_195.0
            for (i, s) in segments.enumerated() {
                let u = lieux[s.0], v = lieux[s.1]
                let ux = (u.lon - q.lon) * kx, uy = (u.lat - q.lat) * ky, dx = (v.lon - u.lon) * kx, dy = (v.lat - u.lat) * ky
                let l = dx * dx + dy * dy, t = l == 0 ? 0 : min(1, max(0, -(ux * dx + uy * dy) / l))
                let d = hypot(ux + t * dx, uy + t * dy)
                guard d < accroche else { continue }
                let g = racine(s.0)
                if d < r[g]?.d ?? .infinity { r[g] = (PointTrace(lat: u.lat + t * (v.lat - u.lat), lon: u.lon + t * (v.lon - u.lon)), i, d) }
            }
            return r
        }
        let da = accroches(a), db = accroches(b)
        guard let g = Set(da.keys).intersection(db.keys).min(by: { da[$0]!.d + db[$0]!.d < da[$1]!.d + db[$1]!.d }), let x = da[g], let y = db[g] else { return nil }

        // Deux sommets de plus : le départ et l'arrivée, posés au milieu de leur segment.
        let dep = lieux.count, arr = dep + 1
        lieux += [x.p, y.p]; suite += [[], []]
        let sx = segments[x.s], sy = segments[y.s]
        if sx.3 >= 0 { suite[dep].append((sx.1, x.p.distance(lieux[sx.1]) * sx.2)) }
        if sx.3 <= 0 { suite[dep].append((sx.0, x.p.distance(lieux[sx.0]) * sx.2)) }
        if sy.3 >= 0 { suite[sy.0].append((arr, y.p.distance(lieux[sy.0]) * sy.2)) }
        if sy.3 <= 0 { suite[sy.1].append((arr, y.p.distance(lieux[sy.1]) * sy.2)) }
        if x.s == y.s {
            let avance = lieux[sx.0].distance(x.p) <= lieux[sx.0].distance(y.p)
            if sx.3 == 0 || (sx.3 > 0) == avance { suite[dep].append((arr, x.p.distance(y.p) * sx.2)) }
        }

        var cout = [Double](repeating: .infinity, count: lieux.count), venu = [Int](repeating: -1, count: lieux.count), clos = [Bool](repeating: false, count: lieux.count)
        var tas: [(Double, Int)] = []
        func pousser(_ e: (Double, Int)) {
            tas.append(e); var i = tas.count - 1
            while i > 0, tas[(i - 1) / 2].0 > tas[i].0 { tas.swapAt(i, (i - 1) / 2); i = (i - 1) / 2 }
        }
        func tirer() -> Int {
            let r = tas[0].1, d = tas.removeLast()
            if !tas.isEmpty {
                tas[0] = d; var i = 0
                while true {
                    var k = 2 * i + 1
                    if k >= tas.count { break }
                    if k + 1 < tas.count, tas[k + 1].0 < tas[k].0 { k += 1 }
                    if tas[k].0 >= tas[i].0 { break }
                    tas.swapAt(i, k); i = k
                }
            }
            return r
        }
        cout[dep] = 0; pousser((0, dep))
        while !tas.isEmpty {
            let i = tirer()
            if i == arr { break }
            if clos[i] { continue }
            clos[i] = true
            for (j, d) in suite[i] where !clos[j] && cout[i] + d < cout[j] {
                cout[j] = cout[i] + d; venu[j] = i
                pousser((cout[j] + lieux[j].distance(y.p) * 0.998, j))
            }
        }
        guard cout[arr].isFinite else { return nil }
        var r = [lieux[arr]], i = arr
        while venu[i] >= 0 { i = venu[i]; if lieux[i] != r.last { r.append(lieux[i]) } }
        return r.count > 1 ? r.reversed() : [x.p, y.p]
    }

    /// Ajoute des points pour que deux voisins soient à 25 m au plus : le profil d'altitude suit ainsi le terrain.
    public static func affiner(_ p: [PointTrace]) -> [PointTrace] {
        guard var r = p.first.map({ [$0] }) else { return [] }
        for (u, v) in zip(p, p.dropFirst()) {
            let n = max(1, Int((u.distance(v) / 25).rounded(.up)))
            for i in 1...n { let t = Double(i) / Double(n); r.append(PointTrace(lat: u.lat + t * (v.lat - u.lat), lon: u.lon + t * (v.lon - u.lon))) }
        }
        return r
    }

    /// Altitude du terrain à chaque point. En cas de trou dans les données, aucune altitude n'est donnée.
    public static func altitudes(_ p: [PointTrace]) async throws -> [PointTrace] {
        let e = try await Relief.altitudes(p)
        return zip(p, e).map { PointTrace(lat: $0.lat, lon: $0.lon, ele: $1) }
    }
}

private extension Substring {
    init(decoding d: Data, as: UTF8.Type) { self = Substring(String(decoding: d, as: UTF8.self)) }
}
