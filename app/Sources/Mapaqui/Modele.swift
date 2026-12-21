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
        /// Autre échange avec la montre : intitulé, avancement.
        case transfert(String, Double)
    }
    enum Liaison: Equatable { case recherche, absente, presente(EtatMontre), souci(String) }
    enum Etendue: String, CaseIterable, Identifiable { case zone = "Zone libre", region = "Pays ou région"; var id: String { rawValue } }
    enum Fond: String, CaseIterable, Identifiable {
        case plan = "Plan", topo = "Topo", osm = "OSM", velo = "Vélo", ign = "IGN", satellite = "Satellite"
        var id: String { rawValue }
        var detail: String {
            switch self {
            case .plan: "Plan d'Apple"
            case .topo: "Topo, sentiers et relief (OpenTopoMap)"
            case .osm: "OSM, la carte OpenStreetMap"
            case .velo: "Vélo, pistes et voies cyclables (CyclOSM)"
            case .ign: "IGN, le plan officiel (France)"
            case .satellite: "Satellite"
            }
        }
        /// Mention à afficher sur la carte ; Apple affiche déjà la sienne.
        var credit: String? {
            switch self {
            case .plan, .satellite: nil
            case .topo: "© OpenStreetMap, SRTM  ·  Fond © OpenTopoMap (CC-BY-SA)"
            case .osm: "© les contributeurs d'OpenStreetMap"
            case .velo: "© OpenStreetMap  ·  Fond CyclOSM, hébergé par OpenStreetMap France"
            case .ign: "© IGN, Géoplateforme"
            }
        }
    }
    enum Balisage: String, CaseIterable, Identifiable { case rando = "Randonnée (GR, PR…)", velo = "Vélo (véloroutes)", vtt = "VTT"; var id: String { rawValue } }
    enum Onglet: String, CaseIterable, Identifiable { case carte = "Carte", trace = "Tracé"; var id: String { rawValue } }

    @Published var nom = "Fenouillèdes" { didSet { if nom != oldValue { invalider() } } }
    @Published var zone = Zone(ouest: 2.440, sud: 42.765, est: 2.565, nord: 42.855) { didSet { if zone != oldValue { invalider() } } }
    @Published var theme = Theme.rando { didSet { if theme != oldValue { invalider() } } }
    @Published var options = Modele.optionsGardees() { didSet { if options != oldValue { invalider(); garderOptions() } } }
    @Published var fond = Fond.plan
    @Published var balisage: Balisage?
    /// Les sentiers ne se voient bien que sur le fond topo : on l'affiche en ouvrant les tracés.
    @Published var onglet = Onglet.carte { didSet {
        guard onglet != oldValue else { return }
        if onglet == .trace, fond == .plan { fond = .topo } else if onglet == .carte, fond == .topo { fond = .plan }
        if onglet == .trace, let z = tracage.trace.emprise { cadrer?(z) }
    } }
    let tracage: ModeleTrace
    @Published var etendue = Etendue.zone { didSet { if etendue != oldValue { changerEtendue() } } }
    @Published var regionChoisie = "france" { didSet { if regionChoisie != oldValue { changerEtendue() } } }
    @Published private(set) var etatRegion: EtatRegion?
    @Published private(set) var pretes: Set<String> = []
    let regions: [Region]
    private let parId: [String: Region]
    @Published private(set) var phase = Phase.reglage
    @Published private(set) var liaison = Liaison.recherche
    @Published var recherche = ""
    @Published private(set) var resultats: [MKMapItem] = []
    @Published var alerte: String?
    /// Fenêtre des cartes de la montre ouverte : elle affiche elle-même les alertes.
    @Published var gestion = false { didSet { if gestion, !oldValue { lireTraces() } } }
    enum ListeTraces: Equatable { case lecture(Double), prete([TraceMontre]), souci(String) }
    @Published private(set) var traces = ListeTraces.lecture(0)
    private let cacheTraces = FileManager.default.temporaryDirectory.appendingPathComponent("mapaqui-traces-\(ProcessInfo.processInfo.processIdentifier)")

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
    private var avantVaste: Int?
    private let montre: Montre
    let dossier: URL

    init() {
        let env = ProcessInfo.processInfo.environment
        let res = env["TOPO_RESSOURCES"].map { URL(fileURLWithPath: $0) } ?? Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
        dossier = Rangement.dossier()
        tracage = ModeleTrace(dossier: dossier)
        fabrique = Fabrique(ressources: res, travail: dossier)
        grande = GrandeCarte(ressources: res, travail: dossier)
        regions = Region.toutes(res)
        parId = Dictionary(uniqueKeysWithValues: regions.map { ($0.id, $0) })
        pretes = grande.pretes(regions)
        fiches = FicheCarte.lire(dossier)
        montre = Montre(outil: (Bundle.main.executableURL ?? res).deletingLastPathComponent().appendingPathComponent("montre-mtp"),
                        volumes: URL(fileURLWithPath: env["TOPO_VOLUMES"] ?? "/Volumes")) // TOPO_VOLUMES : fausse montre pour les essais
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
    var appareil: Appareil { etatMontre?.appareil ?? .montre }
    var occupe: Bool { switch phase { case .creation, .envoi, .transfert: true; default: false } }
    /// Région ou France entière ; `nil` pour une zone libre.
    var region: Region? {
        etendue == .zone ? nil : parId[regionChoisie]
    }
    /// « États-Unis, Amérique du Nord »
    func situation(_ r: Region) -> String { r.parent.flatMap { parId[$0]?.nom } ?? r.continent ?? "" }
    var etapes: [Etape] { region == nil ? [.donnees, .relief, .fabrication] : Etape.allCases }
    var tropGrande: Bool { region == nil && zone.surfaceKm2 > Zone.surfaceMax }
    var nomValide: Bool { !nom.trimmingCharacters(in: .whitespaces).isEmpty }
    var peutCreer: Bool { !occupe && !tropGrande && nomValide && !(region != nil && etatRegion?.tropGrande == true) }
    var carte: CarteFaite? { switch phase { case .prete(let c), .envoyee(let c), .envoi(let c, _): c; default: nil } }
    var peutEnvoyer: Bool { if case .prete = phase { etatMontre?.marque == .garmin } else { false } }
    /// Réglages des cartes créées ici, par nom de fichier sur l'appareil.
    @Published private(set) var fiches: [String: FicheCarte] = [:]
    var peutEnvoyerTrace: Bool { !occupe && etatMontre?.marque == .garmin }
    var dejaPresente: Bool { carte.map { c in etatMontre?.cartes.contains { $0.fichier == c.nomMontre } ?? false } ?? false }
    /// Les autres cartes ajoutées peuvent se superposer à la nôtre.
    var autresCartes: [CarteMontre] { etatMontre?.cartes.filter { !$0.deGarmin && $0.fichier != carte?.nomMontre } ?? [] }

    // Les choix d'affichage sont retrouvés à la prochaine ouverture.
    private static func optionsGardees() -> Options {
        var o = Rangement.reglage("options").flatMap { try? JSONDecoder().decode(Options.self, from: $0) } ?? Options()
        if !UserDefaults.standard.bool(forKey: "pointsRemarquables") {
            o.completer()
            UserDefaults.standard.set(try? JSONEncoder().encode(o), forKey: "options"); UserDefaults.standard.set(true, forKey: "pointsRemarquables")
        }
        return o
    }
    private func garderOptions() {
        var o = options
        if let e = avantVaste { o.equidistance = e } // réglage provisoire d'un grand pays
        if let d = try? JSONEncoder().encode(o) { UserDefaults.standard.set(d, forKey: "options") }
    }

    private func invalider() { if !occupe { phase = .reglage } }

    private func changerEtendue() {
        invalider()
        etatRegion = nil
        // 20 m par défaut pour un grand pays (taille du fichier) ; on rend ensuite le réglage d'avant.
        if region?.vaste == true {
            if avantVaste == nil { avantVaste = options.equidistance; options.equidistance = max(20, options.equidistance) }
        } else if let e = avantVaste { options.equidistance = e; avantVaste = nil }
        guard let r = region else { cadrer?(zone); return }
        nom = r.nom
        cadrer?(r.emprise)
        actualiserRegion()
    }

    func actualiserRegion() {
        guard let r = region else { return }
        let g = grande
        pretes = g.pretes(regions)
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
        let n = nom.trimmingCharacters(in: .whitespaces), z = zone, t = theme, o = options, f = fabrique, g = grande, r = region, d = dossier
        let fiche = FicheCarte(nom: n, zone: r == nil ? z : nil, region: r?.id, theme: t.id, options: o)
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
                FicheCarte.garder(fiche, pour: c.nomMontre, dans: d); fiches = FicheCarte.lire(d)
            } catch is CancellationError { phase = .reglage }
            catch let e as URLError where e.code == .cancelled { phase = .reglage }
            catch { phase = .erreur(error.localizedDescription) }
        }
    }

    /// Reprend les réglages d'une carte déjà faite et la refait avec les données du jour.
    func refaire(_ f: FicheCarte) {
        guard !occupe else { return }
        if let r = f.region { guard parId[r] != nil else { alerte = "Cette région n'existe plus dans Mapaqui."; return } }
        gestion = false; onglet = .carte
        if let r = f.region { etendue = .region; regionChoisie = r } else if let z = f.zone { etendue = .zone; zone = z; cadrer?(z) }
        nom = f.nom
        theme = Theme.tous.first { $0.id == f.theme } ?? theme
        options = f.options
        if let r = region { grande.oublier(r); etatRegion = nil }
        creer()
    }

    func annuler() { travail?.cancel() }
    func recommencer() { if !occupe { phase = .reglage } }

    func envoyer() {
        guard peutEnvoyer, case .prete(let c) = phase else { return }
        phase = .envoi(c, 0)
        chrono = nil; restant = nil
        let eveil = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Envoi à la montre")
        let m = montre, ancienne = etatMontre?.cartes.first { $0.fichier == c.nomMontre && $0.modifiable }
        travail = Task {
            defer { ProcessInfo.processInfo.endActivity(eveil) }
            await attendreLiaison()
            do {
                if let ancienne { try await m.supprimer(ancienne) } // même nom : la nouvelle version remplace l'ancienne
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
        guard etatMontre?.marque == .polar else { return }
        let m = montre
        transferer("Envoi de \(f.lastPathComponent)") { try await m.envoyerPolar(f, avancement: $0) }
    }

    func envoyerTrace(_ f: URL, nom: String, fini: @escaping @MainActor () -> Void) {
        let m = montre
        transferer("Envoi du tracé", fini: fini) { av in
            defer { try? FileManager.default.removeItem(at: f) }
            try await m.envoyerTrace(f, nom: nom, avancement: av)
        }
    }

    // MARK: Cartes de la montre

    /// Un échange avec la montre à la fois ; on revient ensuite à l'état précédent.
    private func transferer(_ titre: String, fini: (@MainActor () -> Void)? = nil, _ action: @escaping @Sendable (@escaping @Sendable (Double) -> Void) async throws -> Void) {
        guard !occupe else { return }
        let avant = phase
        phase = .transfert(titre, 0); chrono = nil; restant = nil
        let eveil = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: titre)
        travail = Task {
            defer { ProcessInfo.processInfo.endActivity(eveil) }
            await attendreLiaison()
            do {
                try await action { p in
                    Task { @MainActor [weak self] in if case .transfert(titre, _) = self?.phase { self?.phase = .transfert(titre, p); self?.estimer(titre, p) } }
                }
                fini?()
            } catch is CancellationError {} catch { alerte = error.localizedDescription }
            phase = avant
            await actualiserMontre()
            if gestion { lireTraces() }
        }
    }

    // MARK: Tracés de la montre

    /// Relit les parcours de l'appareil. La liste déjà affichée reste visible pendant la relecture.
    func lireTraces() {
        guard etatMontre?.marque == .garmin else { return }
        if case .prete = traces {} else { traces = .lecture(0) }
        let m = montre, c = cacheTraces
        Task {
            await attendreLiaison()
            guard !occupe, !lecture else { return }
            lecture = true
            defer { lecture = false }
            do {
                traces = .prete(try await m.traces(cache: c) { p in
                    Task { @MainActor [weak self] in if case .lecture = self?.traces { self?.traces = .lecture(p) } }
                })
            } catch { traces = .souci(error.localizedDescription) }
        }
    }

    func supprimer(_ l: [TraceMontre]) {
        let m = montre, t = l.filter(\.supprimable)
        guard !t.isEmpty else { return }
        transferer(t.count == 1 ? "Suppression de « \(t[0].nom) »" : "Suppression de \(t.count) tracés") { av in
            for (i, x) in t.enumerated() { try await m.supprimerTrace(x); av(Double(i + 1) / Double(t.count)) }
        }
    }

    /// Envoie des GPX ou des FIT du Mac, sans passer par l'onglet Tracé.
    func ajouterTraces(_ l: [URL]) {
        guard peutEnvoyerTrace else { return }
        let m = montre, a = tracage.activite
        transferer(l.count == 1 ? "Envoi de \(l[0].lastPathComponent)" : "Envoi de \(l.count) tracés") { av in
            for (i, u) in l.enumerated() {
                let (nom, fit) = try await Trace.pourAppareil(u, a)
                let f = FileManager.default.temporaryDirectory.appendingPathComponent("mapaqui-\(UUID().uuidString).fit")
                try fit.write(to: f)
                defer { try? FileManager.default.removeItem(at: f) }
                try await m.envoyerTrace(f, nom: Fabrique.nomFichier(nom) + ".fit") { av((Double(i) + $0) / Double(l.count)) }
            }
        }
    }

    /// Ouvre un parcours de la montre dans l'onglet Tracé, pour le voir ou le modifier.
    func ouvrir(_ t: TraceMontre) {
        guard let u = t.copie, !tracage.calcul else { return }
        gestion = false; onglet = .trace
        tracage.ouvrir(u, nom: t.nom)
    }

    func supprimer(_ l: [CarteMontre]) {
        let m = montre, cartes = l.filter(\.modifiable)
        guard !cartes.isEmpty else { return }
        transferer(cartes.count == 1 ? "Suppression de « \(cartes[0].titre) »" : "Suppression de \(cartes.count) cartes") { av in
            for (i, c) in cartes.enumerated() { try await m.supprimer(c); av(Double(i + 1) / Double(cartes.count)) }
        }
    }

    func sauvegarder(_ c: CarteMontre, vers u: URL) {
        let m = montre
        transferer("Copie de « \(c.titre) » sur le Mac") { try await m.recuperer(c, vers: u, avancement: $0) }
    }

    /// Ajoute un fichier de carte déjà présent sur le Mac.
    func ajouter(_ f: URL) {
        let m = montre, o = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard etatMontre?.marque == .garmin else { return }
        // Une image de carte Garmin porte « DSKIMG » à l'octet 16 : évite d'envoyer une image disque au hasard.
        let tete = (try? FileHandle(forReadingFrom: f))?.readData(ofLength: 22) ?? Data()
        guard tete.count == 22, Data(tete.suffix(6)) == Data("DSKIMG".utf8), o < 4_290_000_000 else { alerte = "« \(f.lastPathComponent) » n'est pas une carte Garmin utilisable."; return }
        let c = CarteFaite(fichier: f, nom: f.lastPathComponent, nomMontre: f.lastPathComponent, octets: o)
        transferer("Envoi de \(f.lastPathComponent)") { try await m.envoyer(c, avancement: $0) }
    }

    // MARK: Montre

    private var lecture = false
    private func attendreLiaison() async { while lecture { try? await Task.sleep(for: .milliseconds(200)) } }

    func actualiserMontre() async {
        // Un seul accès USB à la fois.
        switch phase { case .envoi, .transfert: return; default: break }
        guard !lecture else { return }
        lecture = true
        defer { lecture = false }
        do { liaison = try await montre.etat().map(Liaison.presente) ?? .absente }
        catch { liaison = .souci(error.localizedDescription) }
        // Appareil débranché : au suivant, on repart d'une liste vide.
        if etatMontre == nil { traces = .lecture(0) } else if gestion, traces == .lecture(0) { lireTraces() }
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
        if onglet == .trace { // on déplace la vue, sans toucher à la carte en préparation
            let d = 2.0 / 111
            cadrer?(Zone(ouest: c.longitude - d, sud: c.latitude - d, est: c.longitude + d, nord: c.latitude + d))
            recherche = ""; resultats = []; return
        }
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
