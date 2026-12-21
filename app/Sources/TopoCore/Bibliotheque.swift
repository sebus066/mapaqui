import Foundation

/// Tracé rangé sur l'ordinateur, avec ses étapes : il se rouvre tel qu'il a été dessiné.
public struct TraceGardee: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var nom: String
    public var activite: Activite
    public var date: Date
    public var distance: Double
    public var montee, descente: Double?
    public var etapes: [PointTrace]
    public var troncons: [[PointTrace]]

    public init(id: String = UUID().uuidString, nom: String, activite: Activite, date: Date = Date(), etapes: [PointTrace], troncons: [[PointTrace]]) {
        self.id = id; self.nom = nom; self.activite = activite; self.date = date; self.etapes = etapes; self.troncons = troncons
        let t = Trace(nom: nom, points: Self.points(troncons))
        distance = t.distance; montee = t.denivele?.montee; descente = t.denivele?.descente
    }
    /// Les tronçons mis bout à bout, sans répéter les points de jonction.
    public static func points(_ troncons: [[PointTrace]]) -> [PointTrace] {
        var p: [PointTrace] = []
        for t in troncons { p += p.last == t.first ? Array(t.dropFirst()) : t }
        return p
    }
}

/// « Mes tracés » : un fichier par tracé, dans le dossier de l'application.
public struct Bibliotheque: Sendable {
    public let dossier: URL
    public init(dans parent: URL) { dossier = parent.appendingPathComponent("traces") }

    private func fichier(_ id: String) -> URL { dossier.appendingPathComponent(id.filter { $0.isLetter || $0.isNumber || $0 == "-" } + ".json") }

    /// Du plus récent au plus ancien. Un fichier abîmé est ignoré.
    public func liste() -> [TraceGardee] {
        let l = (try? FileManager.default.contentsOfDirectory(at: dossier, includingPropertiesForKeys: nil)) ?? []
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return l.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? d.decode(TraceGardee.self, from: $0) } }
            .sorted { $0.date > $1.date }
    }

    public func garder(_ t: TraceGardee) throws {
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        try e.encode(t).write(to: fichier(t.id), options: .atomic)
    }

    public func oublier(_ id: String) throws {
        let f = fichier(id)
        if FileManager.default.fileExists(atPath: f.path) { try FileManager.default.removeItem(at: f) }
    }
}

/// Réglages d'une carte créée, pour pouvoir la refaire plus tard avec des données à jour.
public struct FicheCarte: Codable, Equatable, Sendable {
    public var nom: String
    /// Zone libre, ou identifiant d'un pays ou d'une région.
    public var zone: Zone?
    public var region: String?
    public var theme: String
    public var options: Options
    public var date: Date

    public init(nom: String, zone: Zone?, region: String?, theme: String, options: Options, date: Date = Date()) {
        self.nom = nom; self.zone = zone; self.region = region; self.theme = theme; self.options = options; self.date = date
    }
    /// Au-delà de six mois, les chemins et les commerces ont souvent changé.
    public static let ageMax: TimeInterval = 182 * 86_400
    public func ancienne(_ maintenant: Date = Date()) -> Bool { maintenant.timeIntervalSince(date) > Self.ageMax }

    /// Fiches rangées par nom de fichier sur l'appareil (« TM_Fenouilledes.img »).
    public static func lire(_ parent: URL) -> [String: FicheCarte] {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: parent.appendingPathComponent("cartes.json"))).flatMap { try? d.decode([String: FicheCarte].self, from: $0) } ?? [:]
    }
    public static func garder(_ f: FicheCarte, pour nomMontre: String, dans parent: URL) {
        var l = lire(parent); l[nomMontre] = f
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = .sortedKeys
        try? e.encode(l).write(to: parent.appendingPathComponent("cartes.json"), options: .atomic)
    }
}
