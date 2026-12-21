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
