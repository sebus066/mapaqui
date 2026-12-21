import Foundation

/// Rectangle géographique, en degrés.
public struct Zone: Equatable, Codable, Sendable {
    public var ouest, sud, est, nord: Double

    public init(ouest: Double, sud: Double, est: Double, nord: Double) {
        self.ouest = min(ouest, est); self.est = max(ouest, est)
        self.sud = min(sud, nord); self.nord = max(sud, nord)
    }

    public static let surfaceMax = 600.0

    public var largeurKm: Double { (est - ouest) * 111.32 * cos((nord + sud) / 2 * .pi / 180) }
    public var hauteurKm: Double { (nord - sud) * 110.57 }
    public var surfaceKm2: Double { largeurKm * hauteurKm }

    /// Vrai si le rectangle rencontre l'un de ces polygones (anneaux [longitude, latitude]).
    func touche(_ anneaux: [[[Double]]]) -> Bool {
        for a in anneaux where a.count > 2 {
            var dedans = false // coin sud-ouest dans le polygone
            var p = a[a.count - 1]
            for q in a {
                if coupe(p, q) { return true }
                if (p[1] > sud) != (q[1] > sud), ouest < (q[0] - p[0]) * (sud - p[1]) / (q[1] - p[1]) + p[0] { dedans.toggle() }
                p = q
            }
            if dedans { return true }
        }
        return false
    }

    /// Le segment passe-t-il dans le rectangle ? (Liang-Barsky)
    private func coupe(_ p: [Double], _ q: [Double]) -> Bool {
        var debut = 0.0, fin = 1.0
        let dx = q[0] - p[0], dy = q[1] - p[1]
        let bords: [(Double, Double)] = [(-dx, p[0] - ouest), (dx, est - p[0]), (-dy, p[1] - sud), (dy, nord - p[1])]
        for (d, e) in bords {
            if d == 0 { if e < 0 { return false } } else if d < 0 { debut = max(debut, e / d) } else { fin = min(fin, e / d) }
        }
        return debut <= fin
    }

    /// Découpe en morceaux d'au plus `pas` degrés de côté.
    func morceaux(_ pas: Double) -> [Zone] {
        let nx = max(1, Int(((est - ouest) / pas).rounded(.up))), ny = max(1, Int(((nord - sud) / pas).rounded(.up)))
        let dx = (est - ouest) / Double(nx), dy = (nord - sud) / Double(ny)
        var liste: [Zone] = []
        for j in 0..<ny {
            for i in 0..<nx {
                let o = ouest + Double(i) * dx, s = sud + Double(j) * dy
                liste.append(Zone(ouest: o, sud: s, est: o + dx, nord: s + dy))
            }
        }
        return liste
    }
}

public struct Souci: LocalizedError {
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public struct Options: Equatable, Codable, Sendable {
    public var courbes = true
    public var equidistance = 10
    public var batiments = true
    public var reperes = true
    public var commerces = false
    public init() {}
}
