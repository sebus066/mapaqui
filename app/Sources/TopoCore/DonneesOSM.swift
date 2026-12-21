import Foundation

/// Télécharge OpenStreetMap par morceaux, puis fusionne sans doublon.
struct DonneesOSM {
    let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        c.httpAdditionalHeaders = ["User-Agent": "TopoMontre/0.1"]
        return URLSession(configuration: c)
    }()

    func telecharger(_ zone: Zone, avancement: @escaping @Sendable (Double) -> Void) async throws -> [Data] {
        let morceaux = zone.morceaux(0.065)
        var resultats: [Data] = []
        var faits = 0
        // Deux requêtes à la fois au plus, par respect pour le serveur d'OpenStreetMap.
        try await withThrowingTaskGroup(of: [Data].self) { groupe in
            var suite = morceaux.makeIterator()
            for _ in 0..<2 { if let z = suite.next() { groupe.addTask { try await self.morceau(z, niveau: 0) } } }
            while let d = try await groupe.next() {
                resultats += d
                faits += 1
                avancement(Double(faits) / Double(morceaux.count))
                if let z = suite.next() { groupe.addTask { try await self.morceau(z, niveau: 0) } }
            }
        }
        return resultats
    }

    private func morceau(_ z: Zone, niveau: Int) async throws -> [Data] {
        let boite = String(format: "%.6f,%.6f,%.6f,%.6f", locale: Locale(identifier: "en_US_POSIX"), z.ouest, z.sud, z.est, z.nord)
        let url = URL(string: "https://api.openstreetmap.org/api/0.6/map?bbox=\(boite)")!
        var essai = 0
        while true {
            try Task.checkCancellation()
            var code = 0
            do {
                let (d, r) = try await session.data(from: url)
                code = (r as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 { return [d] }
            } catch let e as URLError where e.code != .cancelled {
                if essai >= 2 { throw Souci("OpenStreetMap ne répond pas. Vérifie ta connexion Internet, puis réessaie.") }
            }
            // 400 : trop d'objets dans le morceau, on le coupe en quatre.
            if code == 400, niveau < 4 {
                var tout: [Data] = []
                for q in z.morceaux(max(z.est - z.ouest, z.nord - z.sud) / 2 + 1e-9) { tout += try await morceau(q, niveau: niveau + 1) }
                return tout
            }
            essai += 1
            if essai > 3 { throw Souci("Le serveur OpenStreetMap refuse la demande pour le moment (code \(code)). Réessaie dans quelques minutes.") }
            try await Task.sleep(for: .seconds(Double(essai) * 4))
        }
    }

    /// Le serveur écrit un élément principal par ligne, décalé d'une seule espace.
    static func fusionner(_ morceaux: [Data], zone: Zone, courbes: (noeuds: String, chemins: String), vers url: URL) throws -> Int {
        var vus = Set<String>()
        var sections: [String: Data] = ["node": Data(), "way": Data(), "relation": Data()]
        for d in morceaux {
            var genre = "", garder = false
            var i = d.startIndex
            while i < d.endIndex {
                let fin = d[i...].firstIndex(of: 10) ?? d.endIndex
                let ligne = d[i..<fin]
                i = fin < d.endIndex ? fin + 1 : fin
                let b = [UInt8](ligne.prefix(3))
                if b.count == 3, b[0] == 32, b[1] == 60 {
                    if b[2] != 47 { // début d'élément
                        let tete = String(decoding: ligne.prefix(60), as: UTF8.self)
                        genre = ["node", "way", "relation"].first { tete.hasPrefix(" <\($0) id=\"") } ?? ""
                        garder = false
                        if !genre.isEmpty, let id = tete.split(separator: "\"").dropFirst().first { garder = vus.insert(genre + id).inserted }
                    }
                }
                if garder, b.count == 3, b[0] == 32 { sections[genre]!.append(ligne); sections[genre]!.append(10) }
            }
        }
        guard !sections["way"]!.isEmpty else { throw Souci("Cette zone ne contient aucune donnée OpenStreetMap.") }
        let l = Locale(identifier: "en_US_POSIX")
        var s = Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<osm version=\"0.6\">\n".utf8)
        s.append(Data(String(format: " <bounds minlat=\"%.7f\" minlon=\"%.7f\" maxlat=\"%.7f\" maxlon=\"%.7f\"/>\n", locale: l, zone.sud, zone.ouest, zone.nord, zone.est).utf8))
        s.append(sections["node"]!); s.append(Data(courbes.noeuds.utf8))
        s.append(sections["way"]!); s.append(Data(courbes.chemins.utf8))
        s.append(sections["relation"]!); s.append(Data("</osm>\n".utf8))
        try s.write(to: url)
        return vus.count
    }
}
