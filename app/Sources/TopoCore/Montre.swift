import Foundation

public struct CarteMontre: Identifiable, Equatable, Sendable {
    public let fichier: String
    public let octets: Int64
    public var id: String { fichier }
    /// Seules les cartes créées ici peuvent être supprimées.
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

public enum Marque: String, Sendable { case garmin, polar }

public struct EtatMontre: Equatable, Sendable {
    public let marque: Marque
    public let modele: String
    public let capacite, libre: Int64
    public let cartes: [CarteMontre]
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

    /// Copie une carte officielle, téléchargée depuis Polar Flow, sur une montre Polar.
    public func envoyerPolar(_ f: URL, avancement: @escaping @Sendable (Double) -> Void) async throws {
        try await commande(["envoyer-polar", f.path], ligne: progres(avancement))
    }

    public func supprimer(_ fichier: String) async throws {
        if let d = etatVolume()?.dossier {
            guard CarteMontre(fichier: fichier, octets: 0).creeeIci, !fichier.contains("/") else { throw Souci(texte("suppression")) }
            return try FileManager.default.removeItem(at: d.appendingPathComponent(fichier))
        }
        try await commande(["supprimer", fichier])
    }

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
        case "absente": "La montre n'est pas branchée."
        case "occupee": "La montre est branchée mais ne répond pas. Ferme Garmin Express ou Polar FlowSync, puis débranche et rebranche la montre."
        case "modele": "Cette carte n'est pas faite pour la montre branchée."
        case "existe": "Une carte porte déjà ce nom sur la montre."
        case "place": "Il n'y a pas assez de place sur la montre."
        case "verification": "La copie semble incomplète. Supprime la carte de la montre, puis renvoie-la."
        case "introuvable": "Cette carte n'est plus sur la montre."
        case "suppression": "La montre a refusé la suppression."
        default: "La liaison avec la montre a été interrompue. Rebranche-la, puis réessaie."
        }
    }
}
