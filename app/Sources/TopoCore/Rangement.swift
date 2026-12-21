import Foundation

/// Dossier des cartes et des données. L'application s'appelait « Topo Montre » : son dossier et ses réglages sont repris.
public enum Rangement {
    public static func dossier(dans parent: URL = .applicationSupportDirectory) -> URL {
        let fm = FileManager.default
        let nouveau = parent.appendingPathComponent("Mapaqui"), ancien = parent.appendingPathComponent("TopoMontre")
        if !fm.fileExists(atPath: nouveau.path), fm.fileExists(atPath: ancien.path) {
            // Une fabrication en cours y écrit encore : on déplacera à une prochaine ouverture.
            guard !occupe(ancien), (try? fm.moveItem(at: ancien, to: nouveau)) != nil else { return ancien }
        }
        try? fm.createDirectory(at: nouveau, withIntermediateDirectories: true)
        return nouveau
    }

    static func occupe(_ d: URL) -> Bool {
        let donnees = d.appendingPathComponent("donnees")
        let regions = (try? FileManager.default.contentsOfDirectory(at: donnees, includingPropertiesForKeys: nil)) ?? []
        return regions.contains { r in
            let v = open(r.appendingPathComponent("verrou").path, O_RDWR)
            guard v >= 0 else { return false }
            defer { close(v) }
            return flock(v, LOCK_EX | LOCK_NB) != 0
        }
    }

    public static func reglage(_ cle: String) -> Data? {
        UserDefaults.standard.data(forKey: cle) ?? UserDefaults(suiteName: "fr.local.topomontre")?.data(forKey: cle)
    }
}
