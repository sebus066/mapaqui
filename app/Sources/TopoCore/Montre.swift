import Foundation

public struct CarteMontre: Identifiable, Equatable, Sendable {
    public let fichier: String
    public let octets: Int64
    public var id: String { fichier }
    public init(fichier: String, octets: Int64) { self.fichier = fichier; self.octets = octets }
    public var creeeIci: Bool { fichier.hasPrefix("TM_") }
    public var titre: String {
        let n = String(fichier.dropLast(4))
        return (creeeIci ? String(n.dropFirst(3)) : n).replacingOccurrences(of: "_", with: " ")
    }
    /// Fonds livrés par Garmin : gmap*.img et D1234567A.img.
    public var deGarmin: Bool {
        let n = fichier.lowercased()
        return n.hasPrefix("gmap") || n.range(of: #"^d\d{7}[a-z]\.img$"#, options: .regularExpression) != nil
    }
}

extension CarteMontre {
    /// Carte ajoutée après coup : elle peut être sauvegardée et supprimée. Les fonds de Garmin, jamais.
    public var modifiable: Bool {
        fichier.lowercased().hasSuffix(".img") && !fichier.hasPrefix(".") && !deGarmin && !fichier.contains { "/\\\t\n".contains($0) }
    }
}

/// Parcours présent sur l'appareil, avec sa copie de lecture sur le Mac.
public struct TraceMontre: Identifiable, Equatable, Sendable {
    public let dossier, fichier: String
    public let octets: Int64
    /// `nil` si l'appareil n'a pas laissé lire le fichier.
    public let copie: URL?
    public let nom: String
    public let distance, montee: Double?
    public var id: String { dossier + "/" + fichier }
    /// Déposé, mais pas encore rangé : l'appareil le fera une fois débranché.
    public var enAttente: Bool { dossier == "NewFiles" }
    public var lisible: Bool { distance != nil }
    /// Sans copie, impossible de vérifier que c'est toujours le même fichier.
    public var supprimable: Bool { copie != nil }

    /// `nil` pour un fichier de « NewFiles » qui n'est pas un parcours : séance, réglages…
    init?(dossier: String, fichier: String, octets: Int64, copie: URL?) {
        let d = copie.flatMap { try? Data(contentsOf: $0) }, type = d.flatMap(FIT.type)
        if dossier == "NewFiles" ? type != 6 : type != nil && type != 6 { return nil }
        let base = String(fichier.dropLast(4)), t = d.flatMap { $0.count > 12 ? try? FIT.lire($0, nom: base) : nil }
        self.dossier = dossier; self.fichier = fichier; self.octets = octets; self.copie = copie
        nom = t?.nom ?? base; distance = t?.distance; montee = t?.denivele?.montee
    }
}

public enum Marque: String, Sendable { case garmin, polar }

/// Famille d'appareil, pour parler de « l'Edge » ou de « la montre ».
public enum Appareil: Sendable {
    case montre, edge, gps
    init(_ modele: String) {
        let m = modele.lowercased()
        self = m.contains("edge") ? .edge
            : ["gpsmap", "etrex", "oregon", "montana", "dakota", "colorado", "inreach", "alpha", "astro", "rino", "monterra"].contains(where: m.contains) ? .gps : .montre
    }
    public var nom: String { switch self { case .montre: "la montre"; case .edge: "l'Edge"; case .gps: "le GPS" } }
    /// « à la montre », « de la montre »
    public var a: String { switch self { case .montre: "à la montre"; case .edge: "à l'Edge"; case .gps: "au GPS" } }
    public var de: String { switch self { case .montre: "de la montre"; case .edge: "de l'Edge"; case .gps: "du GPS" } }
}

public struct EtatMontre: Equatable, Sendable {
    public let marque: Marque
    public let modele: String
    public let capacite, libre: Int64
    public let cartes: [CarteMontre]
    public var appareil: Appareil { Appareil(modele) }
    /// Dossier « Garmin » des appareils qui se montent comme une clé USB ; `nil` en MTP.
    public var dossier: URL?
    /// Garmin livre un fond « gmap… » sur tous ses modèles à cartes.
    public var afficheDesCartes: Bool { marque == .polar || cartes.contains { $0.fichier.lowercased().hasPrefix("gmap") } }
}

public struct Montre: Sendable {
    let outil: URL, volumes: URL
    public init(outil: URL, volumes: URL = URL(fileURLWithPath: "/Volumes")) { self.outil = outil; self.volumes = volumes }

    /// `nil` si aucune montre n'est branchée.
    public func etat() async throws -> EtatMontre? {
        if let v = etatVolume() { return v }
        let r = try await lancer(outil, ["info"])
        var marque = Marque.garmin, modele = "", cap: Int64 = 0, libre: Int64 = 0, cartes: [CarteMontre] = [], complet = false
        for l in r.sortie.split(separator: "\n") {
            let c = l.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if c[0] == "MONTRE", c.count == 5 { marque = Marque(rawValue: c[1]) ?? .garmin; modele = c[2]; cap = Int64(c[3]) ?? 0; libre = Int64(c[4]) ?? 0 }
            if c[0] == "CARTE", c.count == 3 { cartes.append(CarteMontre(fichier: c[1], octets: Int64(c[2]) ?? 0)) }
            if c[0] == "FIN" { complet = true }
        }
        if let e = erreur(r.sortie) { if e == "absente" { return nil }; throw Souci(texte(e)) }
        guard complet else { throw Souci(texte("occupee")) }
        return EtatMontre(marque: marque, modele: modele, capacite: cap, libre: libre, cartes: cartes)
    }

    public func envoyer(_ c: CarteFaite, avancement: @escaping @Sendable (Double) -> Void) async throws {
        if let v = etatVolume(), let d = v.dossier { return try await copier(c, dans: d, libre: v.libre, avancement) }
        try await commande(["envoyer", c.fichier.path, c.nomMontre], ligne: progres(avancement))
    }

    /// Dépose un parcours FIT. L'appareil le range dans ses parcours quand on le débranche.
    public func envoyerTrace(_ f: URL, nom: String, avancement: @escaping @Sendable (Double) -> Void) async throws {
        guard Self.nomDeTrace(nom) else { throw Souci(texte("envoi")) }
        if let v = etatVolume(), let d = v.dossier {
            let fm = FileManager.default, depot = d.appendingPathComponent("NewFiles"), fin = depot.appendingPathComponent(nom)
            var dossier: ObjCBool = false
            guard fm.fileExists(atPath: depot.path, isDirectory: &dossier), dossier.boolValue else { throw Souci(texte("parcours")) }
            guard !fm.fileExists(atPath: fin.path) else { throw Souci(texte("existe-trace")) }
            guard octets(f) > 0, octets(f) + 2_000_000 < v.libre else { throw Souci(texte("place")) }
            do {
                try fm.copyItem(at: f, to: fin)
                let h = try FileHandle(forUpdating: fin); try h.synchronize(); try h.close()
                guard fm.contentsEqual(atPath: f.path, andPath: fin.path) else { throw Souci(texte("verification")) }
            } catch {
                try? fm.removeItem(at: fin)
                throw Souci(texte("envoi"))
            }
            return avancement(1)
        }
        try await commande(["envoyer-trace", f.path, nom], ligne: progres(avancement))
    }

    static let dossiersTraces = ["Courses", "NewFiles"]

    /// Parcours de l'appareil. Chacun est copié dans `cache` pour connaître son vrai nom et sa distance.
    public func traces(cache: URL, avancement: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> [TraceMontre] {
        let fm = FileManager.default
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        var l: [TraceMontre] = []
        if let d = etatVolume()?.dossier {
            for n in Self.dossiersTraces {
                let lu = (try? fm.contentsOfDirectory(at: d.appendingPathComponent(n), includingPropertiesForKeys: [.isRegularFileKey])) ?? []
                for u in lu where Self.nomDeTrace(u.lastPathComponent) && (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    let o = octets(u), copie = cache.appendingPathComponent("\(n)-\(u.lastPathComponent)")
                    guard o <= 20_000_000 else { continue }
                    let ok = (try? Data(contentsOf: u).write(to: copie, options: .atomic)) != nil
                    if let t = TraceMontre(dossier: n, fichier: u.lastPathComponent, octets: o, copie: ok ? copie : nil) { l.append(t) }
                }
            }
        } else {
            let r = try await lancer(outil, ["traces", cache.path], ligne: progres(avancement))
            if let e = erreur(r.sortie) { throw Souci(texte(e)) }
            guard r.code == 0, r.sortie.split(separator: "\n").contains("FIN") else { throw Souci(texte("interrompu")) }
            for x in r.sortie.split(separator: "\n") {
                let c = x.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard c.count == 5, c[0] == "TRACE" else { continue }
                if let t = TraceMontre(dossier: c[1], fichier: c[2], octets: Int64(c[3]) ?? 0, copie: c[4].isEmpty ? nil : URL(fileURLWithPath: c[4])) { l.append(t) }
            }
        }
        return l.sorted { $0.nom.localizedStandardCompare($1.nom) == .orderedAscending }
    }

    public func supprimerTrace(_ t: TraceMontre) async throws {
        guard Self.nomDeTrace(t.fichier), Self.dossiersTraces.contains(t.dossier), let copie = t.copie else { throw Souci(texte("nom-trace")) }
        if let d = etatVolume()?.dossier {
            let u = d.appendingPathComponent(t.dossier).appendingPathComponent(t.fichier)
            guard FileManager.default.contentsEqual(atPath: u.path, andPath: copie.path) else { throw Souci(texte("change")) }
            do { return try FileManager.default.removeItem(at: u) } catch { throw Souci(texte("suppression")) }
        }
        try await commande(["supprimer-trace", t.dossier, t.fichier, copie.path])
    }

    private static func nomDeTrace(_ n: String) -> Bool {
        n.count > 4 && n.lowercased().hasSuffix(".fit") && !n.hasPrefix(".") && !n.contains { "/\\\t\n".contains($0) }
    }

    /// Copie une carte officielle, téléchargée depuis Polar Flow, sur une montre Polar.
    public func envoyerPolar(_ f: URL, avancement: @escaping @Sendable (Double) -> Void) async throws {
        try await commande(["envoyer-polar", f.path], ligne: progres(avancement))
    }

    public func supprimer(_ c: CarteMontre) async throws {
        guard c.modifiable else { throw Souci(texte("nom")) }
        if let d = etatVolume()?.dossier {
            let u = d.appendingPathComponent(c.fichier)
            guard octets(u) == c.octets else { throw Souci(texte("introuvable")) }
            do { return try FileManager.default.removeItem(at: u) } catch { throw Souci(texte("suppression")) }
        }
        try await commande(["supprimer", c.fichier, String(c.octets)])
    }

    /// Copie une carte de la montre vers le Mac. Le fichier n'apparaît que s'il est complet.
    public func recuperer(_ c: CarteMontre, vers final: URL, avancement: @escaping @Sendable (Double) -> Void) async throws {
        guard c.modifiable else { throw Souci(texte("nom")) }
        let fm = FileManager.default, partiel = final.appendingPathExtension("partiel")
        let libre = (try? final.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
        guard libre > c.octets + 500_000_000 else { throw Souci("Il n'y a pas assez de place sur le Mac pour cette carte.") }
        try? fm.removeItem(at: partiel)
        defer { try? fm.removeItem(at: partiel) }
        if let d = etatVolume()?.dossier {
            let e = try FileHandle(forReadingFrom: d.appendingPathComponent(c.fichier))
            fm.createFile(atPath: partiel.path, contents: nil)
            let s = try FileHandle(forWritingTo: partiel)
            var fait: Int64 = 0
            while let bloc = try e.read(upToCount: 4 << 20), !bloc.isEmpty {
                try Task.checkCancellation()
                try s.write(contentsOf: bloc)
                fait += Int64(bloc.count); avancement(Double(fait) / Double(max(1, c.octets)))
            }
            try s.close(); try e.close()
        } else {
            try await commande(["recuperer", c.fichier, partiel.path], ligne: progres(avancement))
        }
        guard octets(partiel) == c.octets else { throw Souci(texte("lecture")) }
        if fm.fileExists(atPath: final.path) { _ = try fm.replaceItemAt(final, withItemAt: partiel) } else { try fm.moveItem(at: partiel, to: final) }
    }

    private func octets(_ u: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: u.path)[.size]) as? Int64) ?? -1 }

    // MARK: Appareils montés comme une clé USB (Edge, GPSMAP, eTrex, montres plus anciennes)

    private func etatVolume() -> EtatMontre? {
        let fm = FileManager.default
        for v in (try? fm.contentsOfDirectory(at: volumes, includingPropertiesForKeys: nil)) ?? [] {
            let d = v.appendingPathComponent("Garmin")
            guard let xml = try? String(contentsOf: d.appendingPathComponent("GarminDevice.xml"), encoding: .utf8) else { continue }
            let nom = xml.range(of: #"(?<=<Description>)[^<]+"#, options: .regularExpression).map { String(xml[$0]) } ?? "Garmin"
            let cartes = ((try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
                .filter { $0.pathExtension.lowercased() == "img" && !$0.lastPathComponent.hasPrefix(".") }
                .map { CarteMontre(fichier: $0.lastPathComponent, octets: Int64((try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)) }
            let a = try? fm.attributesOfFileSystem(forPath: v.path)
            return EtatMontre(marque: .garmin, modele: nom, capacite: (a?[.systemSize] as? Int64) ?? 0, libre: (a?[.systemFreeSize] as? Int64) ?? 0, cartes: cartes, dossier: d)
        }
        return nil
    }

    private func copier(_ c: CarteFaite, dans d: URL, libre: Int64, _ av: @escaping @Sendable (Double) -> Void) async throws {
        let fin = d.appendingPathComponent(c.nomMontre)
        guard CarteMontre(fichier: c.nomMontre, octets: c.octets).modifiable else { throw Souci(texte("nom")) }
        guard !FileManager.default.fileExists(atPath: fin.path) else { throw Souci(texte("existe")) }
        guard c.octets + 50_000_000 < libre else { throw Souci(texte("place")) }
        do {
            let e = try FileHandle(forReadingFrom: c.fichier)
            guard FileManager.default.createFile(atPath: fin.path, contents: nil) else { throw Souci(texte("envoi")) }
            let s = try FileHandle(forWritingTo: fin)
            var fait: Int64 = 0
            while let bloc = try e.read(upToCount: 4 << 20), !bloc.isEmpty {
                try Task.checkCancellation()
                try s.write(contentsOf: bloc)
                try s.synchronize() // l'avancement affiché correspond à ce qui est vraiment écrit
                fait += Int64(bloc.count); av(Double(fait) / Double(c.octets))
            }
            try s.close(); try e.close()
            guard fait == c.octets else { throw Souci(texte("verification")) }
        } catch {
            try? FileManager.default.removeItem(at: fin) // ne laisse pas de carte incomplète
            throw error is Souci ? error : Souci(texte("envoi"))
        }
    }

    private func progres(_ av: @escaping @Sendable (Double) -> Void) -> @Sendable (String) -> Void {
        { l in if l.hasPrefix("PROGRES\t"), let p = Double(l.dropFirst(8)) { av(p / 100) } }
    }

    private func commande(_ a: [String], ligne: (@Sendable (String) -> Void)? = nil) async throws {
        let r = try await lancer(outil, a, ligne: ligne)
        if let e = erreur(r.sortie) { throw Souci(texte(e)) }
        guard r.code == 0, r.sortie.split(separator: "\n").contains("FIN") else { throw Souci(texte("envoi")) }
    }

    private func erreur(_ s: String) -> String? {
        s.split(separator: "\n").first { $0.hasPrefix("ERREUR\t") }.map { String($0.split(separator: "\t", omittingEmptySubsequences: false)[1]) }
    }

    private func texte(_ code: String) -> String {
        switch code {
        case "absente": "L'appareil n'est pas branché."
        case "occupee": "L'appareil est branché mais ne répond pas. Ferme Garmin Express ou Polar FlowSync, puis débranche-le et rebranche-le."
        case "modele": "Cette carte n'est pas faite pour l'appareil branché."
        case "existe": "Une carte porte déjà ce nom sur l'appareil."
        case "existe-trace": "Ce tracé attend déjà sur l'appareil. Débranche-le pour qu'il l'enregistre, ou change le nom du tracé."
        case "parcours": "Cet appareil n'accepte pas les parcours par USB."
        case "place": "Il n'y a pas assez de place sur l'appareil."
        case "verification": "La copie semble incomplète. Supprime la carte de l'appareil, puis renvoie-la."
        case "introuvable": "Cette carte n'est plus sur l'appareil."
        case "nom": "Ce fichier est protégé : c'est un fond livré par Garmin, ou ce n'est pas une carte."
        case "nom-trace": "Ce fichier n'est pas un parcours que Mapaqui peut supprimer."
        case "change": "Ce tracé a changé ou n'est plus sur l'appareil. La liste vient d'être relue : vérifie, puis réessaie."
        case "lecture": "La copie vers le Mac a échoué. Rebranche l'appareil, puis réessaie."
        case "suppression": "L'appareil a refusé la suppression."
        default: "La liaison avec l'appareil a été interrompue. Rebranche-le, puis réessaie."
        }
    }
}
