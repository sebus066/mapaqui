import SwiftUI
import MapKit
import TopoCore

@MainActor
final class Modele: ObservableObject {
    enum Phase: Equatable {
        case reglage
        case creation(Etape, Double)
        case prete(CarteFaite)
        case envoi(CarteFaite, Double)
        case envoyee(CarteFaite)
        case erreur(String)
        case envoiPolar(String, Double)
    }
    enum Liaison: Equatable { case recherche, absente, presente(EtatMontre), souci(String) }
    enum Etendue: String, CaseIterable, Identifiable { case zone = "Zone libre", region = "Région", france = "France"; var id: String { rawValue } }
    enum Fond: String, CaseIterable, Identifiable { case plan = "Plan", satellite = "Satellite"; var id: String { rawValue } }

    @Published var nom = "Fenouillèdes" { didSet { if nom != oldValue { invalider() } } }
    @Published var zone = Zone(ouest: 2.440, sud: 42.765, est: 2.565, nord: 42.855) { didSet { if zone != oldValue { invalider() } } }
    @Published var theme = Theme.rando { didSet { if theme != oldValue { invalider() } } }
    @Published var options = Options() { didSet { if options != oldValue { invalider() } } }
    @Published var fond = Fond.plan
    @Published var etendue = Etendue.zone { didSet { if etendue != oldValue { changerEtendue() } } }
    @Published var regionChoisie = "languedoc-roussillon" { didSet { if regionChoisie != oldValue { changerEtendue() } } }
    @Published private(set) var etatRegion: EtatRegion?
    let regions: [Region]
    @Published private(set) var phase = Phase.reglage
    @Published private(set) var liaison = Liaison.recherche
    @Published var recherche = ""
    @Published private(set) var resultats: [MKMapItem] = []
    @Published var alerte: String?

    /// Fourni par la carte : cadrage demandé et zone actuellement visible.
    var cadrer: ((Zone) -> Void)?
    var zoneVisible: (() -> Zone?)?

    private var travail: Task<Void, Never>?
    private var requete: Task<Void, Never>?
    private var veille: Task<Void, Never>?
    private let fabrique: Fabrique
    private let grande: GrandeCarte
    private var chrono: (cle: String, debut: Date, p0: Double)?
    @Published private(set) var restant: String?
    private var avantFrance: Int?
    private let montre: Montre
    let dossier: URL

    init() {
        let env = ProcessInfo.processInfo.environment
        let res = env["TOPO_RESSOURCES"].map { URL(fileURLWithPath: $0) } ?? Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
        dossier = URL.applicationSupportDirectory.appendingPathComponent("TopoMontre")
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        fabrique = Fabrique(ressources: res, travail: dossier)
        grande = GrandeCarte(ressources: res, travail: dossier)
        regions = Region.toutes(res)
        montre = Montre(outil: (Bundle.main.executableURL ?? res).deletingLastPathComponent().appendingPathComponent("montre-mtp"))
        veille = Task { [weak self] in
            while !Task.isCancelled {
                await self?.actualiserMontre()
                // Une fois la montre trouvée, on la laisse tranquille plus longtemps.
                let pause: Double = if case .presente = self?.liaison { 30 } else { 6 }
                try? await Task.sleep(for: .seconds(pause))
            }
        }
    }

    var etatMontre: EtatMontre? { if case .presente(let e) = liaison { e } else { nil } }
    var occupe: Bool { switch phase { case .creation, .envoi, .envoiPolar: true; default: false } }
    /// Région ou France entière ; `nil` pour une zone libre.
    var region: Region? {
        switch etendue {
        case .zone: nil
        case .region: regions.first { $0.id == regionChoisie }
        case .france: regions.first(where: \.estFrance)
        }
    }
    var etapes: [Etape] { region == nil ? [.donnees, .relief, .fabrication] : Etape.allCases }
    var tropGrande: Bool { region == nil && zone.surfaceKm2 > Zone.surfaceMax }
    var nomValide: Bool { !nom.trimmingCharacters(in: .whitespaces).isEmpty }
    var peutCreer: Bool { !occupe && !tropGrande && nomValide }
    var carte: CarteFaite? { switch phase { case .prete(let c), .envoyee(let c), .envoi(let c, _): c; default: nil } }
    var peutEnvoyer: Bool { if case .prete = phase { etatMontre?.marque == .garmin && !dejaPresente } else { false } }
    var dejaPresente: Bool { carte.map { c in etatMontre?.cartes.contains { $0.fichier == c.nomMontre } ?? false } ?? false }
    /// Les autres cartes ajoutées peuvent se superposer à la nôtre.
    var autresCartes: [CarteMontre] { etatMontre?.cartes.filter { !$0.deGarmin && $0.fichier != carte?.nomMontre } ?? [] }

    private func invalider() { if !occupe { phase = .reglage } }

    private func changerEtendue() {
        invalider()
        etatRegion = nil
        // 20 m par défaut pour la France (taille du fichier) ; on rend ensuite le réglage d'avant.
        if etendue == .france {
            if avantFrance == nil { avantFrance = options.equidistance; options.equidistance = max(20, options.equidistance) }
        } else if let e = avantFrance { options.equidistance = e; avantFrance = nil }
        guard let r = region else { cadrer?(zone); return }
        nom = r.estFrance ? "France" : r.nom
        cadrer?(r.emprise)
        actualiserRegion()
    }

    func actualiserRegion() {
        guard let r = region else { return }
        let g = grande
        Task { let e = await g.etat(r); if region == r { etatRegion = e } }
    }

    /// Oublie les données gardées : la prochaine création prendra la version du jour.
    func rafraichirDonnees() {
        guard let r = region, !occupe else { return }
        grande.oublier(r); etatRegion = nil; invalider(); actualiserRegion()
    }

    /// Estimation à partir de la vitesse constatée depuis le début de l'étape.
    private func estimer(_ cle: String, _ p: Double) {
        if chrono?.cle != cle { chrono = (cle, Date(), p); restant = nil; return }
        guard let c = chrono, p - c.p0 > 0.004 else { return }
        let ecoule = Date().timeIntervalSince(c.debut)
        guard ecoule > 6 else { return }
        let m = Int((ecoule * (1 - p) / (p - c.p0) / 60).rounded(.up))
        restant = m < 2 ? "Encore une minute environ" : m < 90 ? "Encore \(m) minutes environ" : "Encore \(m / 60) h \(m % 60 / 10 * 10) environ"
    }

    // MARK: Création et envoi

    func creer() {
        guard peutCreer else { return }
        phase = .creation(.donnees, 0)
        let n = nom.trimmingCharacters(in: .whitespaces), z = zone, t = theme, o = options, f = fabrique, g = grande, r = region
        chrono = nil; restant = nil
        // Une grande carte peut durer des heures : le Mac ne doit pas s'endormir.
        let eveil = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Création d'une carte")
        travail = Task {
            defer { ProcessInfo.processInfo.endActivity(eveil); actualiserRegion() }
            do {
                let suivi: @Sendable (Etape, Double) -> Void = { e, p in
                    Task { @MainActor [weak self] in
                        guard let self, case .creation(let avant, let q) = self.phase else { return }
                        if e.rawValue > avant.rawValue || (e == avant && p > q) { self.phase = .creation(e, p); self.estimer("\(e)", p) }
                    }
                }
                let c = if let r { try await g.creer(nom: n, region: r, theme: t, options: o, avancement: suivi) }
                    else { try await f.creer(nom: n, zone: z, theme: t, options: o, avancement: suivi) }
                phase = .prete(c)
            } catch is CancellationError { phase = .reglage }
            catch let e as URLError where e.code == .cancelled { phase = .reglage }
            catch { phase = .erreur(error.localizedDescription) }
        }
    }

    func annuler() { travail?.cancel() }
    func recommencer() { if !occupe { phase = .reglage } }

    func envoyer() {
        guard peutEnvoyer, case .prete(let c) = phase else { return }
        phase = .envoi(c, 0)
        chrono = nil; restant = nil
        let eveil = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Envoi à la montre")
        let m = montre
        travail = Task {
            defer { ProcessInfo.processInfo.endActivity(eveil) }
            await attendreLiaison()
            do {
                try await m.envoyer(c) { p in
                    Task { @MainActor [weak self] in if case .envoi = self?.phase { self?.phase = .envoi(c, p); self?.estimer("envoi", p) } }
                }
                phase = .envoyee(c)
            } catch {
                phase = .prete(c)
                alerte = error.localizedDescription
            }
            await actualiserMontre()
        }
    }

    /// Polar n'accepte que ses propres fichiers : on copie une carte téléchargée depuis Polar Flow.
    func envoyerPolar(_ f: URL) {
        guard !occupe, etatMontre?.marque == .polar else { return }
        let avant = phase, n = f.lastPathComponent, m = montre
        phase = .envoiPolar(n, 0); chrono = nil; restant = nil
        travail = Task {
            await attendreLiaison()
            do {
                try await m.envoyerPolar(f) { p in
                    Task { @MainActor [weak self] in if case .envoiPolar = self?.phase { self?.phase = .envoiPolar(n, p); self?.estimer("polar", p) } }
                }
            } catch { alerte = error.localizedDescription }
            phase = avant
            await actualiserMontre()
        }
    }

    func supprimer(_ c: CarteMontre) {
        guard c.creeeIci, !occupe else { return }
        let m = montre
        Task {
            await attendreLiaison()
            do { try await m.supprimer(c.fichier) } catch { alerte = error.localizedDescription }
            await actualiserMontre()
        }
    }

    // MARK: Montre

    private var lecture = false
    private func attendreLiaison() async { while lecture { try? await Task.sleep(for: .milliseconds(200)) } }

    func actualiserMontre() async {
        // Un seul accès USB à la fois.
        switch phase { case .envoi, .envoiPolar: return; default: break }
        guard !lecture else { return }
        lecture = true
        defer { lecture = false }
        do { liaison = try await montre.etat().map(Liaison.presente) ?? .absente }
        catch { liaison = .souci(error.localizedDescription) }
    }

    // MARK: Lieux

    func chercher() {
        requete?.cancel()
        let q = recherche.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { resultats = []; return }
        requete = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let r = MKLocalSearch.Request()
            r.naturalLanguageQuery = q
            let rep = try? await MKLocalSearch(request: r).start()
            if !Task.isCancelled { resultats = Array((rep?.mapItems ?? []).prefix(6)) }
        }
    }

    func choisir(_ m: MKMapItem) {
        let c = m.placemark.coordinate
        let dLat = 5.0 / 110.57, dLon = 5.0 / (111.32 * cos(c.latitude * .pi / 180))
        zone = Zone(ouest: c.longitude - dLon, sud: c.latitude - dLat, est: c.longitude + dLon, nord: c.latitude + dLat)
        if let n = m.placemark.locality ?? m.name { nom = n }
        recherche = ""; resultats = []
        if etendue != .zone { let n = nom; etendue = .zone; nom = n } else { cadrer?(zone) }
    }

    /// Ramène le cadre au milieu de ce qui est affiché.
    func cadreIci() {
        guard let v = zoneVisible?() else { return }
        let l = (v.est - v.ouest) * 0.25, h = (v.nord - v.sud) * 0.25
        zone = Zone(ouest: v.ouest + l, sud: v.sud + h, est: v.est - l, nord: v.nord - h)
    }
}
