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
    }
    enum Liaison: Equatable { case recherche, absente, presente(EtatMontre), souci(String) }
    enum Fond: String, CaseIterable, Identifiable { case plan = "Plan", satellite = "Satellite"; var id: String { rawValue } }

    @Published var nom = "Fenouillèdes" { didSet { if nom != oldValue { invalider() } } }
    @Published var zone = Zone(ouest: 2.440, sud: 42.765, est: 2.565, nord: 42.855) { didSet { if zone != oldValue { invalider() } } }
    @Published var theme = Theme.rando { didSet { if theme != oldValue { invalider() } } }
    @Published var options = Options() { didSet { if options != oldValue { invalider() } } }
    @Published var fond = Fond.plan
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
    private let montre: Montre
    let dossier: URL

    init() {
        let env = ProcessInfo.processInfo.environment
        let res = env["TOPO_RESSOURCES"].map { URL(fileURLWithPath: $0) } ?? Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
        dossier = URL.applicationSupportDirectory.appendingPathComponent("TopoMontre")
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        fabrique = Fabrique(ressources: res, travail: dossier)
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
    var occupe: Bool { switch phase { case .creation, .envoi: true; default: false } }
    var tropGrande: Bool { zone.surfaceKm2 > Zone.surfaceMax }
    var nomValide: Bool { !nom.trimmingCharacters(in: .whitespaces).isEmpty }
    var peutCreer: Bool { !occupe && !tropGrande && nomValide }
    var carte: CarteFaite? { switch phase { case .prete(let c), .envoyee(let c), .envoi(let c, _): c; default: nil } }
    var peutEnvoyer: Bool { if case .prete = phase { etatMontre != nil && !dejaPresente } else { false } }
    var dejaPresente: Bool { carte.map { c in etatMontre?.cartes.contains { $0.fichier == c.nomMontre } ?? false } ?? false }
    /// Les autres cartes ajoutées peuvent se superposer à la nôtre.
    var autresCartes: [CarteMontre] { etatMontre?.cartes.filter { !$0.deGarmin && $0.fichier != carte?.nomMontre } ?? [] }

    private func invalider() { if !occupe { phase = .reglage } }

    // MARK: Création et envoi

    func creer() {
        guard peutCreer else { return }
        phase = .creation(.donnees, 0)
        let n = nom.trimmingCharacters(in: .whitespaces), z = zone, t = theme, o = options, f = fabrique
        travail = Task {
            do {
                let c = try await f.creer(nom: n, zone: z, theme: t, options: o) { e, p in
                    Task { @MainActor [weak self] in
                        guard let self, case .creation(let avant, let q) = self.phase else { return }
                        if e.rawValue > avant.rawValue || (e == avant && p > q) { self.phase = .creation(e, p) }
                    }
                }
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
        let m = montre
        travail = Task {
            do {
                try await m.envoyer(c) { p in
                    Task { @MainActor [weak self] in if case .envoi = self?.phase { self?.phase = .envoi(c, p) } }
                }
                phase = .envoyee(c)
            } catch {
                phase = .prete(c)
                alerte = error.localizedDescription
            }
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
        if case .envoi = phase { return }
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
        cadrer?(zone)
    }

    /// Ramène le cadre au milieu de ce qui est affiché.
    func cadreIci() {
        guard let v = zoneVisible?() else { return }
        let l = (v.est - v.ouest) * 0.25, h = (v.nord - v.sud) * 0.25
        zone = Zone(ouest: v.ouest + l, sud: v.sud + h, est: v.est - l, nord: v.nord - h)
    }
}
