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

public struct EtatMontre: Equatable, Sendable {
    public let modele: String
    public let capacite, libre: Int64
    public let cartes: [CarteMontre]
}

public struct Montre: Sendable {
    let outil: URL
    public init(outil: URL) { self.outil = outil }

    /// `nil` si aucune montre n'est branchée.
    public func etat() async throws -> EtatMontre? {
        let r = try await lancer(outil, ["info"])
        var modele = "", cap: Int64 = 0, libre: Int64 = 0, cartes: [CarteMontre] = [], complet = false
        for l in r.sortie.split(separator: "\n") {
            let c = l.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if c[0] == "MONTRE", c.count == 4 { modele = c[1]; cap = Int64(c[2]) ?? 0; libre = Int64(c[3]) ?? 0 }
            if c[0] == "CARTE", c.count == 3 { cartes.append(CarteMontre(fichier: c[1], octets: Int64(c[2]) ?? 0)) }
            if c[0] == "FIN" { complet = true }
        }
        if let e = erreur(r.sortie) { if e == "absente" { return nil }; throw Souci(texte(e)) }
        guard complet else { throw Souci(texte("occupee")) }
        return EtatMontre(modele: modele, capacite: cap, libre: libre, cartes: cartes)
    }

    public func envoyer(_ c: CarteFaite, avancement: @escaping @Sendable (Double) -> Void) async throws {
        try await commande(["envoyer", c.fichier.path, c.nomMontre]) { l in
            if l.hasPrefix("PROGRES\t"), let p = Double(l.dropFirst(8)) { avancement(p / 100) }
        }
    }

    public func supprimer(_ fichier: String) async throws { try await commande(["supprimer", fichier]) }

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
        case "occupee": "La montre est branchée mais ne répond pas. Ferme Garmin Express, puis débranche et rebranche la montre."
        case "existe": "Une carte porte déjà ce nom sur la montre."
        case "place": "Il n'y a pas assez de place sur la montre."
        case "verification": "La copie semble incomplète. Supprime la carte de la montre, puis renvoie-la."
        case "introuvable": "Cette carte n'est plus sur la montre."
        case "suppression": "La montre a refusé la suppression."
        default: "La liaison avec la montre a été interrompue. Rebranche-la, puis réessaie."
        }
    }
}
