import Foundation

public struct PointTrace: Equatable, Codable, Sendable {
    public var lat, lon: Double
    public var ele: Double?
    public init(lat: Double, lon: Double, ele: Double? = nil) { self.lat = lat; self.lon = lon; self.ele = ele }
    /// Mètres. Formule plane : exacte à mieux que 0,1 % entre deux points proches.
    public func distance(_ p: PointTrace) -> Double {
        var dl = p.lon - lon
        if dl > 180 { dl -= 360 } else if dl < -180 { dl += 360 }
        let x = dl * 111_320 * cos((lat + p.lat) / 2 * .pi / 180), y = (p.lat - lat) * 111_195
        return (x * x + y * y).squareRoot()
    }
}

public enum Activite: String, CaseIterable, Codable, Sendable, Identifiable {
    case pied = "À pied", route = "Vélo de route", vtt = "VTT"
    public var id: String { rawValue }
    var sportFIT: UInt8 { self == .pied ? 17 : 2 } // randonnée, cyclisme
    var sousSportFIT: UInt8 { switch self { case .pied: 0; case .route: 7; case .vtt: 8 } }
    /// Rythme habituel, tant que l'utilisateur n'a pas donné le sien.
    public var allure: Allure { switch self { case .pied: Allure(plat: 4.5, montee: 500); case .route: Allure(plat: 22, montee: 800); case .vtt: Allure(plat: 13, montee: 550) } }
    /// Longueur proposée pour une boucle automatique, et la plus grande permise, en km.
    public var boucle: (defaut: Double, max: Double) { switch self { case .pied: (10, 40); case .route: (50, 120); case .vtt: (25, 80) } }
}

/// Vitesse sur le plat (km/h) et montée (mètres par heure), pour la durée estimée.
public struct Allure: Equatable, Codable, Sendable {
    public var plat, montee: Double
    public init(plat: Double, montee: Double) { self.plat = plat; self.montee = montee }
}

public struct Trace: Equatable, Sendable {
    public var nom: String
    public var points: [PointTrace]
    public init(nom: String, points: [PointTrace]) { self.nom = nom; self.points = points }

    /// Distance depuis le départ, en mètres, pour chaque point.
    public var cumul: [Double] {
        var d = 0.0
        return points.indices.map { i in if i > 0 { d += points[i - 1].distance(points[i]) }; return d }
    }
    public var distance: Double { cumul.last ?? 0 }

    /// Montée et descente cumulées. On ne compte un changement de sens qu'au-delà de 5 m, sinon le bruit s'additionne.
    public var denivele: (montee: Double, descente: Double)? {
        let e = points.compactMap(\.ele)
        guard e.count > 1, e.count == points.count else { return nil }
        var haut = 0.0, bas = 0.0, ref = e[0]
        for x in e { if x - ref >= 5 { haut += x - ref; ref = x } else if ref - x >= 5 { bas += ref - x; ref = x } }
        return (haut, bas)
    }

    /// Secondes depuis le départ, pour chaque point. Le temps de montée s'ajoute à celui du plat.
    public func temps(_ a: Allure) -> [Double] {
        let v = max(0.5, a.plat) / 3.6, vm = max(50, a.montee) / 3600
        var t = 0.0
        return points.indices.map { i in
            if i > 0 { t += points[i - 1].distance(points[i]) / v + max(0, (points[i].ele ?? 0) - (points[i - 1].ele ?? points[i].ele ?? 0)) / vm }
            return t
        }
    }

    /// Pente en %, lissée sur une centaine de mètres, pour chaque point. `nil` sans altitudes.
    public var pentes: [Double]? {
        guard denivele != nil else { return nil }
        let c = cumul, e = points.map { $0.ele ?? 0 }
        var a = 0, b = 0
        return points.indices.map { i in
            while c[i] - c[a] > 50 { a += 1 }
            b = max(b, i)
            while b < points.count - 1, c[b] - c[i] < 50 { b += 1 }
            let d = c[b] - c[a]
            return d > 1 ? (e[b] - e[a]) / d * 100 : 0
        }
    }
    /// 0 : moins de 5 %, 1 : 5 à 10 %, 2 : 10 à 15 %, 3 : 15 à 20 %, 4 : 20 % et plus. Montée ou descente.
    public static func classe(pente p: Double) -> Int { let x = abs(p); return x < 5 ? 0 : x < 10 ? 1 : x < 15 ? 2 : x < 20 ? 3 : 4 }
    public static let couleursPentes = ["#2E9E4F", "#E8B90C", "#F07F1A", "#D62B1F", "#7A1030"]
    public static let nomsPentes = ["moins de 5 %", "5 à 10 %", "10 à 15 %", "15 à 20 %", "20 % et plus"]

    public var emprise: Zone? {
        guard let o = points.map(\.lon).min(), let e = points.map(\.lon).max(), let s = points.map(\.lat).min(), let n = points.map(\.lat).max() else { return nil }
        return Zone(ouest: o - 0.002, sud: s - 0.002, est: e + 0.002, nord: n + 0.002)
    }

    // MARK: Fichiers

    /// Ouvre un GPX ou un FIT. `autres` : nombre de tracés laissés de côté (on garde le plus long).
    public static func lire(_ u: URL) throws -> (trace: Trace, autres: Int) {
        guard let d = try? Data(contentsOf: u) else { throw Souci("Le fichier « \(u.lastPathComponent) » ne s'ouvre pas.") }
        let nom = u.deletingPathExtension().lastPathComponent
        if d.count > 12, d[8..<12] == Data(".FIT".utf8) { return (try FIT.lire(d, nom: nom), 0) }
        return try LecteurGPX.lire(d, nom: nom)
    }

    /// Fichier FIT à envoyer. Un parcours FIT part tel quel, avec ses éventuelles indications de virage.
    public static func pourAppareil(_ u: URL, _ a: Activite) async throws -> (nom: String, fit: Data) {
        var t = try lire(u).trace
        if let d = try? Data(contentsOf: u), FIT.type(d) == 6 { return (t.nom, d) }
        if t.points[0].ele == nil, let p = try? await Chemins.altitudes(t.points) { t.points = p }
        return (t.nom, t.fit(a))
    }

    public func gpx() -> Data {
        func x(_ s: String) -> String {
            let propre = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 }))
            return propre.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let l = Locale(identifier: "en_US_POSIX")
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"Mapaqui\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n<metadata><name>\(x(nom))</name></metadata>\n<trk><name>\(x(nom))</name><trkseg>\n"
        for p in points {
            s += String(format: "<trkpt lat=\"%.7f\" lon=\"%.7f\">", locale: l, p.lat, p.lon) + (p.ele.map { String(format: "<ele>%.1f</ele>", locale: l, $0) } ?? "") + "</trkpt>\n"
        }
        return Data((s + "</trkseg></trk>\n</gpx>\n").utf8)
    }

    public func fit(_ a: Activite, allure: Allure? = nil) -> Data { FIT.ecrire(self, a, allure ?? a.allure) }
}

private final class LecteurGPX: NSObject, XMLParserDelegate {
    var traces: [Trace] = [], points: [PointTrace] = [], nom = "", nomFichier = ""
    var chemin: [String] = [], texte = "", p: PointTrace?

    static func lire(_ d: Data, nom: String) throws -> (trace: Trace, autres: Int) {
        let l = LecteurGPX(), x = XMLParser(data: d)
        x.delegate = l; x.shouldProcessNamespaces = true
        let ok = x.parse()
        guard ok || !l.traces.isEmpty else { throw Souci("Ce fichier n'est pas un tracé GPX ou FIT lisible.") }
        let bons = l.traces.filter { $0.points.count > 1 }
        guard var t = bons.max(by: { $0.distance < $1.distance }) else { throw Souci("Ce fichier ne contient aucun tracé.") }
        if t.nom.isEmpty { t.nom = l.nomFichier.isEmpty ? nom : l.nomFichier }
        // Quelques altitudes manquantes fausseraient le profil : on les recalculera toutes.
        if t.points.contains(where: { $0.ele == nil }) { for i in t.points.indices { t.points[i].ele = nil } }
        return (t, bons.count - 1)
    }
    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName q: String?, attributes a: [String: String]) {
        chemin.append(e); texte = ""
        if e == "trk" || e == "rte" { points = []; nom = "" }
        if e == "trkpt" || e == "rtept", let la = a["lat"].flatMap(Double.init), let lo = a["lon"].flatMap(Double.init), abs(la) <= 90, abs(lo) <= 180 { p = PointTrace(lat: la, lon: lo) }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { texte += s }
    func parser(_ parser: XMLParser, foundCDATA d: Data) { texte += String(decoding: d, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName q: String?) {
        chemin.removeLast()
        let t = texte.trimmingCharacters(in: .whitespacesAndNewlines), parent = chemin.last ?? ""
        switch e {
        case "ele": p?.ele = Double(t).flatMap { $0.isFinite ? $0 : nil }
        case "name" where parent == "trk" || parent == "rte": nom = t
        case "name" where parent == "metadata" || parent == "gpx": nomFichier = t
        case "trkpt", "rtept": if let p { points.append(p) }; p = nil
        case "trk", "rte": traces.append(Trace(nom: nom, points: points))
        default: break
        }
        texte = ""
    }
}
