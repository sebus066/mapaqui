import Foundation
import CryptoKit

/// Version plus récente publiée sur GitHub.
public struct MiseAJour: Sendable, Equatable {
    public let version: String, octets: Int64
    let fichier: URL, empreinte: String

    public static let page = URL(string: "https://github.com/sebus066/mapaqui/releases/latest")!
    /// TOPO_MAJ : autre adresse, pour les essais.
    static var source: URL {
        ProcessInfo.processInfo.environment["TOPO_MAJ"].flatMap(URL.init(string:)) ?? URL(string: "https://api.github.com/repos/sebus066/mapaqui/releases/latest")!
    }

    /// `nil` si `actuelle` est déjà la dernière version pour Mac.
    public static func chercher(actuelle: String, source: URL? = nil) async throws -> MiseAJour? {
        var q = URLRequest(url: source ?? Self.source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (d, r) = try await URLSession.shared.data(for: q)
        if let h = r as? HTTPURLResponse, h.statusCode != 200 { throw Souci("GitHub ne répond pas comme prévu (code \(h.statusCode)). Réessaie plus tard.") }
        return try lire(d, actuelle: actuelle)
    }

    static func lire(_ d: Data, actuelle: String) throws -> MiseAJour? {
        struct Publication: Decodable {
            struct Fichier: Decodable { let name: String, size: Int64, digest: String?, browser_download_url: URL }
            let tag_name: String, assets: [Fichier]
        }
        let p = try JSONDecoder().decode(Publication.self, from: d)
        let v = p.tag_name.hasPrefix("v") ? String(p.tag_name.dropFirst()) : p.tag_name
        guard plusRecente(v, que: actuelle), let f = p.assets.first(where: { $0.name.hasSuffix("-Mac.dmg") }),
              let e = f.digest, e.hasPrefix("sha256:") else { return nil } // sans empreinte, rien à contrôler : on ne propose pas
        return MiseAJour(version: v, octets: f.size, fichier: f.browser_download_url, empreinte: String(e.dropFirst(7)).lowercased())
    }

    /// 0.10.0 est plus récente que 0.9.1.
    static func plusRecente(_ a: String, que b: String) -> Bool {
        func n(_ s: String) -> [Int]? { let l = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }; return l.contains(nil) ? nil : l.compactMap { $0 } }
        guard let x = n(a), let y = n(b) else { return false }
        for i in 0..<max(x.count, y.count) {
            let (p, q) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if p != q { return p > q }
        }
        return false
    }

    /// Où installer : à la place de l'app ouverte, ou dans Applications si elle tourne depuis l'image disque.
    public static func cible(_ app: URL) -> URL {
        let p = app.path
        return p.hasPrefix("/Volumes/") || p.contains("/AppTranslocation/") ? URL(fileURLWithPath: "/Applications").appendingPathComponent(app.lastPathComponent) : app
    }

    /// Télécharge, contrôle, puis remplace `cible`. L'ancienne app reste en place jusqu'au dernier moment.
    public func installer(cible: URL, identifiant: String, avancement: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        let atelier = fm.temporaryDirectory.appendingPathComponent("mapaqui-maj-\(UUID().uuidString)")
        try fm.createDirectory(at: atelier, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: atelier) }

        let suivi = SuiviTelechargement(avancement)
        let (recu, r) = try await URLSession.shared.download(from: fichier, delegate: suivi)
        if let h = r as? HTTPURLResponse, h.statusCode != 200 { throw Souci("Le téléchargement a échoué (code \(h.statusCode)). Réessaie plus tard.") }
        let image = atelier.appendingPathComponent("maj.dmg")
        try fm.moveItem(at: recu, to: image)
        guard try Self.sha256(image) == empreinte else { throw Souci("Le fichier téléchargé est abîmé. Rien n'a été changé : réessaie.") }

        let monte = atelier.appendingPathComponent("image")
        try fm.createDirectory(at: monte, withIntermediateDirectories: true)
        let hdi = URL(fileURLWithPath: "/usr/bin/hdiutil")
        guard try await lancer(hdi, ["attach", "-quiet", "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", monte.path, image.path]).code == 0 else { throw Souci("La mise à jour ne s'ouvre pas. Rien n'a été changé.") }
        // La copie se fait à côté de l'app : l'échange final est alors immédiat.
        let neuve = cible.deletingLastPathComponent().appendingPathComponent(".mapaqui-maj-\(UUID().uuidString).app")
        defer { try? fm.removeItem(at: neuve) }
        let copie: Result<Void, Error>
        do {
            let app = monte.appendingPathComponent("Mapaqui.app")
            guard let b = Bundle(url: app), b.bundleIdentifier == identifiant, b.infoDictionary?["CFBundleShortVersionString"] as? String == version else { throw Souci("Ce fichier n'est pas la mise à jour attendue. Rien n'a été changé.") }
            guard try await lancer(URL(fileURLWithPath: "/usr/bin/ditto"), [app.path, neuve.path]).code == 0 else { throw Souci("Impossible d'écrire dans « \(cible.deletingLastPathComponent().lastPathComponent) ». Rien n'a été changé.") }
            guard try await lancer(URL(fileURLWithPath: "/usr/bin/codesign"), ["--verify", "--deep", "--strict", neuve.path]).code == 0 else { throw Souci("La mise à jour est abîmée. Rien n'a été changé.") }
            copie = .success(())
        } catch { copie = .failure(error) }
        let demonter = Process() // même après une annulation
        demonter.executableURL = hdi; demonter.arguments = ["detach", "-quiet", "-force", monte.path]
        try? demonter.run(); demonter.waitUntilExit()
        try copie.get()
        try Task.checkCancellation()
        do {
            if fm.fileExists(atPath: cible.path) { _ = try fm.replaceItemAt(cible, withItemAt: neuve) } else { try fm.moveItem(at: neuve, to: cible) }
        } catch { throw Souci("macOS n'a pas laissé remplacer l'application. Télécharge la nouvelle version depuis la page de Mapaqui.") }
    }

    /// Rouvre l'app dès que celle-ci est fermée.
    public static func relancer(_ app: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open -n \"$2\"", "sh", "\(ProcessInfo.processInfo.processIdentifier)", app.path]
        try p.run()
    }

    static func sha256(_ f: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: f); defer { try? h.close() }
        var s = SHA256()
        while let d = try h.read(upToCount: 1 << 20), !d.isEmpty { s.update(data: d) }
        return s.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

private final class SuiviTelechargement: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let dire: @Sendable (Double) -> Void
    private var suivi: NSKeyValueObservation?
    init(_ dire: @escaping @Sendable (Double) -> Void) { self.dire = dire }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        suivi = task.progress.observe(\.fractionCompleted) { [dire] p, _ in dire(p.fractionCompleted) }
    }
}
