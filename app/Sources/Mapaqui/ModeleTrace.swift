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
        /// Identifiant dans « Mes tracés », si ce tracé y est rangé.
        var garde: String?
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
    /// Rangé dans « Mes tracés » tel quel, sans changement depuis.
    @Published private(set) var sauve = false
    @Published private(set) var mesTraces: [TraceGardee] = []
    @Published var bibliotheque = false { didSet { if bibliotheque { mesTraces = biblio.liste() } } }
    @Published var pentes = UserDefaults.standard.bool(forKey: "pentes") { didSet { UserDefaults.standard.set(pentes, forKey: "pentes") } }
    @Published private var allures: [String: Allure] = Rangement.reglage("allures").flatMap { try? JSONDecoder().decode([String: Allure].self, from: $0) } ?? [:] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(allures), forKey: "allures") }
    }
    @Published var longueurs: [String: Double] = [:]
    /// Dernière boucle proposée, et la direction suivante à essayer.
    @Published private(set) var boucle: (etat: Etat, cap: Int)?
    private(set) var cumul: [Double] = []
    var cadrer: ((Zone) -> Void)?

    private var avant: [Etat] = [], apres: [Etat] = []
    private let chemins: Chemins
    private let biblio: Bibliotheque
    private var tache: Task<Void, Never>?
    private let brouillon: URL

    init(dossier: URL) {
        brouillon = dossier.appendingPathComponent("trace.json")
        chemins = Chemins(cache: dossier); biblio = Bibliotheque(dans: dossier)
        if let d = try? Data(contentsOf: brouillon), let e = try? JSONDecoder().decode(Etat.self, from: d), e.troncons.count == max(0, e.etapes.count - 1) { etat = e; assembler() }
    }

    var vide: Bool { etat.etapes.isEmpty }
    var pret: Bool { trace.points.count > 1 && !calcul }
    var peutAnnuler: Bool { !avant.isEmpty && !calcul }
    var peutRetablir: Bool { !apres.isEmpty && !calcul }
    var enBoucle: Bool { etat.etapes.count > 2 && etat.etapes.first!.distance(etat.etapes.last!) < 30 }
    var nom: String {
        get { etat.nom }
        set { if newValue != etat.nom { etat.nom = newValue; trace.nom = newValue; envoye = false; sauve = false; garder() } }
    }
    /// Rythme de l'utilisateur pour l'activité choisie.
    var allure: Allure {
        get { allures[activite.rawValue] ?? activite.allure }
        set { allures[activite.rawValue] = newValue }
    }
    var allurePerso: Bool { allures[activite.rawValue] != nil }
    func allureParDefaut() { allures[activite.rawValue] = nil }
    var longueurBoucle: Double {
        get { longueurs[activite.rawValue] ?? activite.boucle.defaut }
        set { longueurs[activite.rawValue] = min(activite.boucle.max, max(2, newValue.rounded())) }
    }

    // MARK: Modifications

    private func changer(_ e: Etat) {
        avant.append(etat); if avant.count > 100 { avant.removeFirst() }
        apres = []
        poser(e)
    }
    private func poser(_ e: Etat) { let n = etat.nom; etat = e; etat.nom = e.nom.isEmpty ? n : e.nom; sauve = false; assembler(); garder() }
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

    // MARK: Boucle automatique

    static let caps = [0, 120, 240, 60, 180, 300]
    static func direction(_ cap: Int) -> String {
        ["le nord", "le nord-est", "l'est", "le sud-est", "le sud", "le sud-ouest", "l'ouest", "le nord-ouest"][Int((Double(cap) / 45).rounded()) % 8]
    }
    /// La boucle affichée est celle qui vient d'être proposée.
    var boucleAffichee: Int? { boucle.flatMap { $0.etat == etat ? $0.cap : nil } }

    /// Boucle de la longueur voulue depuis le départ posé ; `autre` essaie la direction suivante.
    func proposerBoucle(autre: Bool = false) {
        guard !calcul else { return }
        guard let depart = etat.etapes.first else { remarque = "Clique d'abord sur la carte pour poser le départ."; return }
        let i = autre ? ((boucleAffichee.flatMap { Self.caps.firstIndex(of: $0) } ?? -1) + 1) % Self.caps.count : 0
        let cap = Self.caps[i], d = longueurBoucle * 1000, act = activite
        calculer { m in
            guard let b = try await m.chemins.boucle(depuis: depart, distance: d, cap: Double(cap), act) else {
                throw Souci("Pas de boucle trouvée vers \(Self.direction(cap)). Essaie une autre direction ou une autre longueur.")
            }
            var t: [[PointTrace]] = []
            for x in b.troncons {
                let p = Chemins.affiner(x)
                do { t.append(try await Chemins.altitudes(p)) } catch is CancellationError { throw CancellationError() }
                catch { m.remarque = "Le relief ne répond pas : pas d'altitude sur ce tracé."; t.append(p) }
            }
            let e = Etat(nom: m.etat.nom, etapes: b.etapes, troncons: t)
            m.boucle = (e, cap)
            if let z = Trace(nom: "", points: TraceGardee.points(t)).emprise { m.cadrer?(z) }
            return e
        }
    }

    // MARK: Mes tracés

    func enregistrer() {
        guard pret else { return }
        let g = TraceGardee(id: etat.garde ?? UUID().uuidString, nom: nom, activite: activite, etapes: etat.etapes, troncons: etat.troncons)
        do {
            try biblio.garder(g)
            etat.garde = g.id; garder(); sauve = true
            mesTraces = biblio.liste()
        } catch { alerte = "Le tracé n'a pas pu être enregistré : \(error.localizedDescription)" }
    }
    func ouvrir(_ g: TraceGardee) {
        guard !calcul else { return }
        bibliotheque = false; remarque = nil
        activite = g.activite
        changer(Etat(nom: g.nom, etapes: g.etapes, troncons: g.troncons, garde: g.id))
        sauve = true
        if let z = trace.emprise { cadrer?(z) }
    }
    func oublier(_ g: TraceGardee) {
        do { try biblio.oublier(g.id) } catch { alerte = "Le tracé n'a pas pu être supprimé : \(error.localizedDescription)"; return }
        if etat.garde == g.id { etat.garde = nil; sauve = false; garder() }
        mesTraces = biblio.liste()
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
        do { try (ext == "gpx" ? trace.gpx() : trace.fit(activite, allure: allure)).write(to: u, options: .atomic) } catch { alerte = "Le fichier n'a pas pu être enregistré : \(error.localizedDescription)" }
    }

    var nomFichier: String { Fabrique.nomFichier(nom) }

    func envoyer(_ m: Modele) {
        guard pret, m.peutEnvoyerTrace else { return }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("mapaqui-\(UUID().uuidString).fit")
        do { try trace.fit(activite, allure: allure).write(to: f) } catch { alerte = error.localizedDescription; return }
        envoye = false
        m.envoyerTrace(f, nom: nomFichier + ".fit") { [weak self] in self?.envoye = true }
    }
}
