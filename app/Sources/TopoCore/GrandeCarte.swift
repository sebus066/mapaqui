import Foundation

public struct Region: Identifiable, Equatable, Codable, Sendable {
    public let id, nom, chemin: String
    /// Numéro stable : il identifie les morceaux de cette carte sur la montre.
    public let num: Int
    public let parent, continent: String?
    /// `false` là où les noms sont écrits dans un autre alphabet.
    public let latin: Bool?
    /// Contours simplifiés : liste d'anneaux [longitude, latitude].
    public let contours: [[[Double]]]

    public static func toutes(_ ressources: URL) -> [Region] {
        guard let d = try? Data(contentsOf: ressources.appendingPathComponent("regions.json")) else { return [] }
        return (try? JSONDecoder().decode([Region].self, from: d)) ?? []
    }
    public var emprise: Zone {
        var p = Array(contours.joined())
        // De part et d'autre du 180e méridien (Fidji, Russie…) : on cadre sur le côté du plus grand morceau.
        if contours.count > 1, let o = p.map({ $0[0] }).min(), let e = p.map({ $0[0] }).max(), e - o > 180, let x = contours.first?.first?[0] {
            p = contours.filter { ($0.first?[0] ?? 0) * x > 0 }.flatMap { $0 }
        }
        return Zone(ouest: p.map { $0[0] }.min() ?? 0, sud: p.map { $0[1] }.min() ?? 0, est: p.map { $0[0] }.max() ?? 1, nord: p.map { $0[1] }.max() ?? 1)
    }
    /// Grand territoire : courbes plus espacées par défaut, pour tenir dans la montre.
    public var vaste: Bool { emprise.surfaceKm2 > 150_000 }
    var url: URL { URL(string: "https://download.geofabrik.de/\(chemin)-latest.osm.pbf")! }
}

/// Ce qui est déjà sur le Mac pour une région, et ce qui reste à télécharger.
public struct EtatRegion: Equatable, Sendable {
    public var octetsATelecharger: Int64
    public var pretes: Bool
    public var date: Date?
    public var octetsSource: Int64 = 0
    /// Au-delà, la carte dépasserait à coup sûr les 4 Go qu'une montre accepte.
    public var tropGrande: Bool { octetsSource > 8_000_000_000 }
}

/// Régions et France entière : fichier complet d'OpenStreetMap, découpé, enrichi du relief, puis assemblé.
/// Chaque étape garde son résultat : changer de style ne refait que la dernière.
public struct GrandeCarte: Sendable {
    let ressources: URL, travail: URL
    public init(ressources: URL, travail: URL) {
        self.ressources = ressources.absoluteURL.standardizedFileURL
        self.travail = travail.absoluteURL.standardizedFileURL
    }

    private var java: URL { ressources.appendingPathComponent("java/bin/java") }
    private var altitudes: URL { travail.appendingPathComponent("donnees/altitudes") }
    private func dossier(_ r: Region) -> URL { travail.appendingPathComponent("donnees/\(r.id)") }
    private func morceaux(_ r: Region) -> URL { dossier(r).appendingPathComponent("morceaux") }
    private func fini(_ d: URL) -> Bool { FileManager.default.fileExists(atPath: d.appendingPathComponent("fini").path) }
    private func terminer(_ d: URL) throws { try Data().write(to: d.appendingPathComponent("fini")) }
    private func taille(_ u: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: u.path)[.size]) as? Int64) ?? 0 }

    /// Régions dont les données sont déjà prêtes sur ce Mac.
    public func pretes(_ r: [Region]) -> Set<String> { Set(r.filter { fini(morceaux($0)) }.map(\.id)) }

    public func etat(_ r: Region) async -> EtatRegion {
        let m = morceaux(r)
        if fini(m) {
            let d = (try? FileManager.default.attributesOfItem(atPath: m.appendingPathComponent("fini").path)[.modificationDate]) as? Date
            return EtatRegion(octetsATelecharger: 0, pretes: true, date: d)
        }
        let total = await tete(r).taille
        let deja = max(taille(dossier(r).appendingPathComponent("source.osm.pbf")), taille(dossier(r).appendingPathComponent("source.osm.pbf.partiel")))
        return EtatRegion(octetsATelecharger: max(0, total - deja), pretes: false, date: nil, octetsSource: total)
    }

    /// Efface les données d'une région (elles pourront être retéléchargées).
    public func oublier(_ r: Region) { try? FileManager.default.removeItem(at: dossier(r)) }

    private func tete(_ r: Region) async -> (taille: Int64, version: String) {
        var q = URLRequest(url: r.url); q.httpMethod = "HEAD"; q.timeoutInterval = 20
        guard let (_, rep) = try? await URLSession.shared.data(for: q), let h = rep as? HTTPURLResponse, h.statusCode == 200 else { return (0, "") }
        return (h.expectedContentLength, h.value(forHTTPHeaderField: "Last-Modified") ?? "")
    }

    public func creer(nom: String, region r: Region, theme: Theme, options: Options,
                      avancement: @escaping @Sendable (Etape, Double) -> Void) async throws -> CarteFaite {
        let fm = FileManager.default
        try fm.createDirectory(at: dossier(r), withIntermediateDirectories: true)
        try fm.createDirectory(at: altitudes, withIntermediateDirectories: true)
        // Deux fabrications simultanées écriraient dans les mêmes fichiers.
        let verrou = open(dossier(r).appendingPathComponent("verrou").path, O_CREAT | O_RDWR, 0o644)
        defer { close(verrou) }
        guard flock(verrou, LOCK_EX | LOCK_NB) == 0 else { throw Souci("« \(r.nom) » est déjà en cours de préparation sur ce Mac. Attends la fin, puis réessaie.") }
        if !fini(morceaux(r)) {
            let source = try await telecharger(r) { avancement(.donnees, $0) }
            try await decouper(r, source) { avancement(.decoupe, $0) }
        }
        let aires = try lireAires(r)
        var relief: URL?
        if options.courbes {
            relief = try await calculerRelief(r, aires, options.equidistance) { avancement(.relief, $0) }
        }
        return try await assembler(nom, r, aires, relief, theme, options) { avancement(.fabrication, $0) }
    }

    // MARK: 1. Téléchargement, avec reprise

    private func telecharger(_ r: Region, _ av: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let fm = FileManager.default, d = dossier(r)
        let final = d.appendingPathComponent("source.osm.pbf"), partiel = d.appendingPathComponent("source.osm.pbf.partiel")
        let marque = d.appendingPathComponent("version.txt")
        if fm.fileExists(atPath: final.path) { return final }
        let t = await tete(r)
        guard !EtatRegion(octetsATelecharger: 0, pretes: false, octetsSource: t.taille).tropGrande else { throw Souci("« \(r.nom) » est trop grand pour tenir sur un appareil Garmin. Choisis plutôt une de ses régions.") }
        guard t.taille > 0 else { throw Souci("Le serveur Geofabrik ne répond pas. Vérifie ta connexion Internet, puis réessaie.") }
        // Le fichier change chaque jour : on ne reprend un téléchargement que si c'est encore le même.
        if (try? String(contentsOf: marque, encoding: .utf8)) != t.version { try? fm.removeItem(at: partiel) }
        try t.version.write(to: marque, atomically: true, encoding: .utf8)
        let libre = (try? d.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
        let besoin = t.taille * 4 + 2_000_000_000
        guard libre + taille(partiel) > besoin else {
            throw Souci("Il faut environ \(besoin / 1_000_000_000) Go libres sur le Mac pour cette carte, et il en reste \(libre / 1_000_000_000).")
        }
        try await suivre({ Double(taille(partiel)) / Double(t.taille) }, av) {
            for essai in 0..<20 {
                let c = try await lancer(URL(fileURLWithPath: "/usr/bin/curl"), ["-fsSL", "--connect-timeout", "20", "--speed-time", "60", "--speed-limit", "1000", "-C", "-", "-o", partiel.path, r.url.absoluteString])
                if c.code == 0 || taille(partiel) == t.taille { return }
                try await Task.sleep(for: .seconds(min(60, 5 * (essai + 1))))
            }
            throw Souci("Le téléchargement s'est interrompu. Relance la création : il reprendra où il s'est arrêté.")
        }
        // Contrôle d'intégrité publié par Geofabrik.
        let (md5, _) = try await URLSession.shared.data(from: URL(string: r.url.absoluteString + ".md5")!)
        let attendu = String(decoding: md5, as: UTF8.self).prefix(32)
        let obtenu = try await lancer(URL(fileURLWithPath: "/sbin/md5"), ["-q", partiel.path]).sortie.prefix(32)
        guard attendu == obtenu else {
            try? fm.removeItem(at: partiel)
            throw Souci("Le fichier téléchargé est abîmé ou a été mis à jour entre-temps. Relance la création.")
        }
        try fm.moveItem(at: partiel, to: final)
        return final
    }

    /// Exécute `travail` en publiant régulièrement une mesure d'avancement.
    private func suivre(_ mesure: @escaping @Sendable () -> Double, _ av: @escaping @Sendable (Double) -> Void, _ travail: @escaping @Sendable () async throws -> Void) async throws {
        let veille = Task { while !Task.isCancelled { av(min(1, mesure())); try? await Task.sleep(for: .seconds(1)) } }
        defer { veille.cancel() }
        try await travail()
    }

    // MARK: 2. Découpage

    private func decouper(_ r: Region, _ source: URL, _ av: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default, d = morceaux(r)
        try? fm.removeItem(at: d)
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
        let total = Double(taille(source))
        try await suivre({ 0.4 + 0.6 * Double(octets(d, "pbf")) / total }, { av(min($0, 0.99)) }) {
            let x = try await lancer(java, ["-Xmx\(memoire)g", "-jar", ressources.appendingPathComponent("splitter/splitter.jar").path,
                                            "--mapid=\(numero(r))", "--max-nodes=1000000", "--output-dir=\(d.path)", source.path], dans: d)
            guard x.code == 0, FileManager.default.fileExists(atPath: d.appendingPathComponent("areas.list").path) else {
                throw Souci("Le découpage de la carte a échoué.\n" + String(x.sortie.suffix(500)))
            }
        }
        try terminer(d)
        try? fm.removeItem(at: source) // les morceaux le remplacent
    }

    private func octets(_ d: URL, _ ext: String) -> Int64 {
        let f = (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return f.filter { $0.pathExtension == ext }.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private var memoire: Int { max(3, min(14, Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) / 2)) }

    /// Numéros de morceaux propres à chaque région, pour que plusieurs cartes cohabitent sur la montre.
    private func numero(_ r: Region) -> Int { 58_000_001 + r.num * 3000 }

    private func lireAires(_ r: Region) throws -> [(id: String, zone: Zone)] {
        // « 58000001: 1900544,409600 to 1978368,444416 », en unités Garmin (360° = 2^24)
        let t = try String(contentsOf: morceaux(r).appendingPathComponent("areas.list"), encoding: .utf8)
        return t.split(separator: "\n").compactMap { l in
            guard !l.hasPrefix("#"), let c = l.firstIndex(of: ":") else { return nil }
            let n = l[l.index(after: c)...].split { !"-0123456789".contains($0) }.compactMap { Double($0) }.map { $0 * 360 / 16_777_216 }
            return n.count == 4 ? (String(l[..<c]), Zone(ouest: n[1], sud: n[0], est: n[3], nord: n[2])) : nil
        }
    }

    // MARK: 3. Relief

    private func calculerRelief(_ r: Region, _ aires: [(id: String, zone: Zone)], _ pas: Int, _ av: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let d = dossier(r).appendingPathComponent("relief-\(pas)")
        if fini(d) { return d }
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        // Un morceau déjà calculé n'est pas refait après une interruption.
        let reste = aires.filter { !FileManager.default.fileExists(atPath: d.appendingPathComponent($0.id).path) }
        var faits = aires.count - reste.count
        try await withThrowingTaskGroup(of: Void.self) { g in
            var suite = reste.makeIterator()
            @Sendable func un(_ a: (id: String, zone: Zone)) async throws {
                let c = try await Relief.courbesParBlocs(a.zone, contours: r.contours, tous: pas, tolerance: 0.25, cache: altitudes)
                try PBF.blocs(c).write(to: d.appendingPathComponent(a.id), options: .atomic)
            }
            for _ in 0..<max(2, ProcessInfo.processInfo.activeProcessorCount - 4) { if let a = suite.next() { g.addTask { try await un(a) } } }
            while try await g.next() != nil {
                faits += 1
                av(Double(faits) / Double(max(1, aires.count)))
                if let a = suite.next() { g.addTask { try await un(a) } }
            }
        }
        try terminer(d)
        return d
    }

    // MARK: 4. Assemblage

    private func assembler(_ nom: String, _ r: Region, _ aires: [(id: String, zone: Zone)], _ relief: URL?, _ theme: Theme, _ options: Options,
                           _ av: @escaping @Sendable (Double) -> Void) async throws -> CarteFaite {
        let fm = FileManager.default, base = Fabrique.nomFichier(nom)
        let atelier = travail.appendingPathComponent("atelier-\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: atelier, withIntermediateDirectories: true)
        let garder = ProcessInfo.processInfo.environment["TOPO_GARDER"] != nil // diagnostic
        defer { if !garder { try? fm.removeItem(at: atelier) } }
        let famille = 8100 + r.num
        let (style, typ) = try StyleCarte(theme: theme, options: options).ecrire(depuis: ressources.appendingPathComponent("style"), dans: atelier, famille: famille)

        let titre = nom.folding(options: .diacriticInsensitive, locale: nil)
        var c = """
        latin1
        lower-case
        route
        order-by-decreasing-area
        add-pois-to-areas
        generate-sea: \(Fabrique.mer)
        family-id: \(famille)
        product-id: 1
        family-name: \(titre)
        series-name: \(titre)
        area-name: \(titre)
        draw-priority: 28
        copyright-message: OpenStreetMap contributors
        name-tag-list: \(Fabrique.noms(latin: r.latin ?? true))
        style-file: \(style.path)
        output-dir: \(atelier.path)
        max-jobs: \(max(1, min(ProcessInfo.processInfo.activeProcessorCount - 2, memoire * 2 / 3)))
        gmapsupp

        """
        for a in aires {
            let s = morceaux(r).appendingPathComponent("\(a.id).osm.pbf"), f = atelier.appendingPathComponent("\(a.id).osm.pbf")
            guard fm.fileExists(atPath: s.path) else { continue }
            try fm.copyItem(at: s, to: f) // copie instantanée sur APFS
            if let relief, let x = try? Data(contentsOf: relief.appendingPathComponent(a.id)), !x.isEmpty {
                let h = try FileHandle(forWritingTo: f); try h.seekToEnd(); try h.write(contentsOf: x); try h.close()
            }
            c += "mapname: \(a.id)\ndescription: \(titre)\ninput-file: \(f.path)\n"
        }
        c += "input-file: \(typ.path)\n"
        let config = atelier.appendingPathComponent("carte.args")
        try c.write(to: config, atomically: true, encoding: .utf8)

        let noms = Set(aires.map { $0.id + ".img" }), n = Double(max(1, aires.count))
        let img = atelier.appendingPathComponent("gmapsupp.img")
        try await suivre({
            let f = (try? FileManager.default.contentsOfDirectory(atPath: atelier.path)) ?? []
            return 0.95 * Double(f.filter(noms.contains).count) / n
        }, av) {
            let x = try await lancer(java, ["-Xmx\(memoire)g", "-Djava.awt.headless=true", "-jar", ressources.appendingPathComponent("mkgmap/mkgmap.jar").path, "-c", config.path], dans: atelier)
            if garder { try? x.sortie.write(to: atelier.appendingPathComponent("mkgmap.log"), atomically: true, encoding: .utf8) }
            guard x.code == 0, taille(img) > 0, !x.sortie.contains("MapFailedExceptions: ") || x.sortie.contains("MapFailedExceptions: 0") else {
                throw Souci("La fabrication de la carte a échoué.\n" + String(x.sortie.suffix(700)))
            }
        }
        let o = taille(img)
        guard o < 4_290_000_000 else {
            throw Souci("La carte ferait \(o / 100_000_000 / 10) Go : les appareils Garmin n'acceptent pas de fichier de plus de 4 Go. Désactive les bâtiments ou espace les courbes de niveau.")
        }
        let nomMontre = "TM_\(base).img", final = travail.appendingPathComponent(nomMontre)
        try? fm.removeItem(at: final)
        try fm.moveItem(at: img, to: final)
        av(1)
        return CarteFaite(fichier: final, nom: nom, nomMontre: nomMontre, octets: o)
    }
}
