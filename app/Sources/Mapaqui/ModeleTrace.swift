import SwiftUI
import UniformTypeIdentifiers
import TopoCore

/// Le tracé en cours : des étapes posées sur la carte, reliées par des tronçons.
@MainActor
final class ModeleTrace: ObservableObject {
    struct Etat: Equatable, Codable {
        var nom = "Mon tracé"
        var etapes: [PointTrace] = []
        /// `troncons[i]` relie l'étape i à l'étape i + 1.
        var troncons: [[PointTrace]] = []
    }
    enum Suivi: String, CaseIterable, Identifiable { case chemins = "Suivre les chemins", droite = "Ligne droite"; var id: String { rawValue } }

    @Published private(set) var etat = Etat()
    @Published var activite = Activite.pied
    @Published var suivi = Suivi.chemins
    @Published private(set) var calcul = false
    @Published var remarque: String?
    @Published var alerte: String?
    @Published private(set) var envoye = false
    /// Point du profil survolé, montré sur la carte.
    @Published var survol: Int?
    @Published private(set) var trace = Trace(nom: "", points: [])
    private(set) var cumul: [Double] = []
    var cadrer: ((Zone) -> Void)?

    private var avant: [Etat] = [], apres: [Etat] = []
    private let chemins = Chemins()
    private var tache: Task<Void, Never>?
    private let brouillon: URL

    init(dossier: URL) {
        brouillon = dossier.appendingPathComponent("trace.json")
        if let d = try? Data(contentsOf: brouillon), let e = try? JSONDecoder().decode(Etat.self, from: d), e.troncons.count == max(0, e.etapes.count - 1) { etat = e; assembler() }
    }

    var vide: Bool { etat.etapes.isEmpty }
    var pret: Bool { trace.points.count > 1 && !calcul }
    var peutAnnuler: Bool { !avant.isEmpty && !calcul }
    var peutRetablir: Bool { !apres.isEmpty && !calcul }
    var enBoucle: Bool { etat.etapes.count > 2 && etat.etapes.first!.distance(etat.etapes.last!) < 30 }
    var nom: String {
        get { etat.nom }
        set { if newValue != etat.nom { etat.nom = newValue; trace.nom = newValue; envoye = false; garder() } }
    }

    // MARK: Modifications

    private func changer(_ e: Etat) {
        avant.append(etat); if avant.count > 100 { avant.removeFirst() }
        apres = []
        poser(e)
    }
    private func poser(_ e: Etat) { let n = etat.nom; etat = e; etat.nom = e.nom.isEmpty ? n : e.nom; assembler(); garder() }
    private func assembler() {
        var p: [PointTrace] = []
        for t in etat.troncons { p += p.last == t.first ? Array(t.dropFirst()) : t }
        // Une seule altitude manquante rendrait le profil faux : on n'en montre alors aucun.
        trace = Trace(nom: etat.nom, points: p); cumul = trace.cumul; survol = nil; envoye = false
    }
    private func garder() { try? JSONEncoder().encode(etat).write(to: brouillon, options: .atomic) }

    func annuler() { guard peutAnnuler else { return }; apres.append(etat); remarque = nil; poser(avant.removeLast()) }
    func retablir() { guard peutRetablir else { return }; avant.append(etat); remarque = nil; poser(apres.removeLast()) }
    func effacer() { guard !vide, !calcul else { return }; remarque = nil; changer(Etat()) }

    func ajouter(_ p: PointTrace, eviter: [PointTrace] = []) {
        guard !calcul else { return }
        guard let d = etat.etapes.last else { remarque = nil; changer(Etat(nom: etat.nom, etapes: [p])); return }
        guard d.distance(p) > 5 else { return }
        calculer { m in
            let t = try await m.troncon(d, p, eviter)
            var e = m.etat
            e.etapes.append(t.last!); e.troncons.append(t)
            m.accrocherDepart(&e, 0)
            return e
        }
    }

    func deplacer(_ i: Int, vers p: PointTrace) {
        guard !calcul, etat.etapes.indices.contains(i) else { return }
        calculer { m in
            var e = m.etat
            e.etapes[i] = p
            if i > 0 { e.troncons[i - 1] = try await m.troncon(e.etapes[i - 1], p); e.etapes[i] = e.troncons[i - 1].last! }
            if i < e.troncons.count { e.troncons[i] = try await m.troncon(e.etapes[i], e.etapes[i + 1]); m.accrocherDepart(&e, i) }
            return e
        }
    }

    func supprimer(_ i: Int) {
        guard !calcul, etat.etapes.indices.contains(i) else { return }
        calculer { m in
            var e = m.etat
            e.etapes.remove(at: i)
            if i == 0 { if !e.troncons.isEmpty { e.troncons.removeFirst() } }
            else if i > e.troncons.count - 1 { e.troncons.removeLast() }
            else { e.troncons[i - 1] = try await m.troncon(e.etapes[i - 1], e.etapes[i]); e.troncons.remove(at: i) }
            return e
        }
    }

    func fermer() { if let p = etat.etapes.first, etat.etapes.count > 1 { ajouter(p, eviter: trace.points) } }

    func allerRetour() {
        guard pret else { return }
        var e = etat
        e.etapes += e.etapes.dropLast().reversed(); e.troncons += e.troncons.reversed().map { $0.reversed() }
        changer(e)
    }
    func inverser() {
        guard pret else { return }
        var e = etat
        e.etapes.reverse(); e.troncons = e.troncons.reversed().map { $0.reversed() }
        changer(e)
    }

    /// Le premier point se pose sur le chemin en même temps que le premier tronçon.
    private func accrocherDepart(_ e: inout Etat, _ i: Int) { if i == 0, let p = e.troncons.first?.first { e.etapes[0] = p } }

    private func calculer(_ f: @escaping @MainActor (ModeleTrace) async throws -> Etat) {
        calcul = true; remarque = nil
        tache = Task {
            defer { calcul = false }
            do { let e = try await f(self); if !Task.isCancelled { changer(e) } }
            catch is CancellationError {} catch let e as URLError where e.code == .cancelled {}
            catch { remarque = error.localizedDescription }
        }
    }
    func arreter() { tache?.cancel() }

    private func troncon(_ a: PointTrace, _ b: PointTrace, _ eviter: [PointTrace] = []) async throws -> [PointTrace] {
        var p = [a, b]
        if suivi == .chemins {
            if let r = try await chemins.relier(a, b, activite, eviter: eviter) {
                p = r
                // Le tronçon part toujours de l'étape précédente, même si elle est à côté du chemin.
                if vide || etat.etapes.count > 1, a.distance(r[0]) > 1 { p.insert(a, at: 0) }
            } else { remarque = activite == .route ? "Aucune route goudronnée ne relie ces deux points : ligne droite à la place." : "Aucun chemin ne relie ces deux points : ligne droite à la place." }
        }
        p = Chemins.affiner(p)
        do { return try await Chemins.altitudes(p) } catch is CancellationError { throw CancellationError() }
        catch { remarque = "Le relief ne répond pas : pas d'altitude sur ce tronçon."; return p }
    }

    // MARK: Fichiers

    static let types = [UTType(filenameExtension: "gpx"), UTType(filenameExtension: "fit")].compactMap { $0 }

    func importer() {
        let p = NSOpenPanel()
        p.message = "Choisis un tracé GPX ou FIT"; p.prompt = "Importer"; p.allowedContentTypes = Self.types
        if p.runModal() == .OK, let u = p.url { ouvrir(u) }
    }

    func ouvrir(_ u: URL, nom: String? = nil) {
        guard !calcul else { return }
        do {
            let (t, autres) = try Trace.lire(u)
            changer(Etat(nom: nom ?? t.nom, etapes: [t.points.first!, t.points.last!], troncons: [t.points]))
            if autres > 0 { remarque = "Ce fichier contient \(autres + 1) tracés : le plus long est ouvert." }
            if let z = trace.emprise { cadrer?(z) }
            guard t.points[0].ele == nil else { return }
            let original = etat
            calcul = true
            tache = Task {
                defer { calcul = false }
                if let p = try? await Chemins.altitudes(t.points), etat.troncons == original.troncons { etat.troncons = [p]; assembler(); garder() }
                else if !Task.isCancelled { remarque = "Le relief ne répond pas : pas d'altitude sur ce tracé." }
            }
        } catch { alerte = error.localizedDescription }
    }

    func exporter(_ ext: String) {
        guard pret else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = nomFichier + "." + ext; p.allowedContentTypes = [UTType(filenameExtension: ext)].compactMap { $0 }
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try (ext == "gpx" ? trace.gpx() : trace.fit(activite)).write(to: u, options: .atomic) } catch { alerte = "Le fichier n'a pas pu être enregistré : \(error.localizedDescription)" }
    }

    var nomFichier: String { Fabrique.nomFichier(nom) }

    func envoyer(_ m: Modele) {
        guard pret, m.peutEnvoyerTrace else { return }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("mapaqui-\(UUID().uuidString).fit")
        do { try trace.fit(activite).write(to: f) } catch { alerte = error.localizedDescription; return }
        envoye = false
        m.envoyerTrace(f, nom: nomFichier + ".fit") { [weak self] in self?.envoye = true }
    }
}
