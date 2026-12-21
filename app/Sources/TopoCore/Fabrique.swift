import Foundation

public enum Etape: Int, CaseIterable, Sendable {
    case donnees, decoupe, relief, fabrication
    public var titre: String {
        switch self {
        case .donnees: "Téléchargement de la carte"
        case .decoupe: "Découpage en morceaux"
        case .relief: "Calcul du relief"
        case .fabrication: "Fabrication de la carte"
        }
    }
}

public struct CarteFaite: Equatable, Sendable {
    public let fichier: URL
    public let nom: String
    public let nomMontre: String
    public let octets: Int64
    public init(fichier: URL, nom: String, nomMontre: String, octets: Int64) {
        self.fichier = fichier; self.nom = nom; self.nomMontre = nomMontre; self.octets = octets
    }
}

/// Lance un programme et lit sa sortie ligne par ligne.
func lancer(_ exe: URL, _ args: [String], dans dossier: URL? = nil, ligne: (@Sendable (String) -> Void)? = nil) async throws -> (code: Int32, sortie: String) {
    let p = Process(), tube = Pipe()
    p.executableURL = exe; p.arguments = args; p.currentDirectoryURL = dossier
    p.standardOutput = tube; p.standardError = tube
    try p.run()
    return try await withTaskCancellationHandler {
        var tout = ""
        for try await l in tube.fileHandleForReading.bytes.lines { tout += l + "\n"; ligne?(l) }
        p.waitUntilExit()
        try Task.checkCancellation()
        return (p.terminationStatus, tout)
    } onCancel: { p.terminate() }
}

public struct Fabrique: Sendable {
    let ressources: URL, travail: URL

    /// `ressources` contient `mkgmap/`, `java/` et `style/`.
    public init(ressources: URL, travail: URL) {
        self.ressources = ressources.absoluteURL.standardizedFileURL
        self.travail = travail.absoluteURL.standardizedFileURL
    }

    /// Hors alphabet latin, le nom anglais est bien plus lisible qu'une translittération automatique.
    static func noms(latin: Bool) -> String { latin ? "name:fr,name" : "name:fr,name:en,int_name,name:latin,name" }

    /// Part des noms écrits dans un autre alphabet, à partir du fichier OpenStreetMap.
    static func estLatin(_ morceaux: [Data]) -> Bool {
        var latins = 0, autres = 0
        let motif = Data("<tag k=\"name\" v=\"".utf8)
        for d in morceaux {
            var i = d.startIndex
            while latins + autres < 5000, let r = d.range(of: motif, in: i..<d.endIndex) {
                i = r.upperBound
                let v = String(decoding: d[i..<(d[i...].firstIndex(of: 34) ?? d.endIndex)], as: UTF8.self)
                let l = v.unicodeScalars.filter { $0.properties.isAlphabetic }
                guard !l.isEmpty else { continue }
                if l.filter({ $0.value > 0x24F && !(0x1E00...0x1EFF).contains($0.value) }).count * 2 > l.count { autres += 1 } else { latins += 1 }
            }
        }
        return autres * 3 <= latins + autres
    }

    static let mer = "multipolygon,extend-sea-sectors,close-gaps=6000,floodblocker"

    /// « Forêt de Boucheville » -> « Foret_de_Boucheville »
    public static func nomFichier(_ nom: String) -> String {
        let plat = nom.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
        let morceaux = plat.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let s = String(morceaux.joined(separator: "_").prefix(28))
        return s.isEmpty ? "Carte" : s
    }

    public func creer(nom: String, zone: Zone, theme: Theme, options: Options,
                      avancement: @escaping @Sendable (Etape, Double) -> Void) async throws -> CarteFaite {
        guard zone.surfaceKm2 <= Zone.surfaceMax else { throw Souci("La zone est trop grande : \(Int(zone.surfaceKm2)) km² pour \(Int(Zone.surfaceMax)) km² au maximum.") }
        let fm = FileManager.default, base = Self.nomFichier(nom)
        let atelier = travail.appendingPathComponent("atelier-\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: atelier, withIntermediateDirectories: true)
        let garder = ProcessInfo.processInfo.environment["TOPO_GARDER"] != nil // diagnostic
        defer { if !garder { try? fm.removeItem(at: atelier) } }

        avancement(.donnees, 0)
        let brut = try await DonneesOSM().telecharger(zone) { avancement(.donnees, $0) }

        avancement(.relief, 0)
        var courbes = (noeuds: "", chemins: "")
        if options.courbes {
            let relief = try await Relief.charger(zone) { avancement(.relief, $0 * 0.8) }
            courbes = Courbe.xml(relief.courbes(tous: options.equidistance, zone: zone))
        }
        try Task.checkCancellation()

        avancement(.fabrication, 0.1)
        let osm = atelier.appendingPathComponent("zone.osm")
        _ = try DonneesOSM.fusionner(brut, zone: zone, courbes: courbes, vers: osm)

        // Numéros propres à chaque nom de carte, stables d'une fabrication à l'autre.
        let h = base.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
        let famille = 4000 + Int(h % 4000), numero = 57_000_000 + Int(h % 900_000)
        let (style, typ) = try StyleCarte(theme: theme, options: options)
            .ecrire(depuis: ressources.appendingPathComponent("style"), dans: atelier, famille: famille)

        avancement(.fabrication, 0.3)
        let titre = nom.folding(options: .diacriticInsensitive, locale: nil)
        let r = try await lancer(ressources.appendingPathComponent("java/bin/java"), [
            "-Xmx2g", "-Djava.awt.headless=true", "-jar", ressources.appendingPathComponent("mkgmap/mkgmap.jar").path,
            "--gmapsupp", "--latin1", "--lower-case", "--route", "--index", "--order-by-decreasing-area", "--add-pois-to-areas",
            "--generate-sea=\(Self.mer)",
            "--family-id=\(famille)", "--product-id=1", "--family-name=\(titre)", "--series-name=\(titre)", "--area-name=\(titre)",
            "--mapname=\(numero)", "--description=\(titre)", "--draw-priority=28",
            "--copyright-message=OpenStreetMap contributors", "--name-tag-list=\(Self.noms(latin: Self.estLatin(brut)))",
            "--style-file=\(style.path)", "--output-dir=\(atelier.path)", osm.path, typ.path,
        ], dans: atelier)
        if garder { try? r.sortie.write(to: atelier.appendingPathComponent("mkgmap.log"), atomically: true, encoding: .utf8) }
        let img = atelier.appendingPathComponent("gmapsupp.img")
        guard r.code == 0, let taille = (try? fm.attributesOfItem(atPath: img.path)[.size]) as? Int64, taille > 0 else {
            throw Souci("La fabrication de la carte a échoué.\n" + String(r.sortie.suffix(600)))
        }
        let nomMontre = "TM_\(base).img", final = travail.appendingPathComponent(nomMontre)
        try? fm.removeItem(at: final)
        try fm.moveItem(at: img, to: final)
        avancement(.fabrication, 1)
        return CarteFaite(fichier: final, nom: nom, nomMontre: nomMontre, octets: taille)
    }
}
