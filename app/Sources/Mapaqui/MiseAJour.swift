import SwiftUI
import TopoCore

/// Cherche une nouvelle version à l'ouverture, et ne l'installe qu'avec l'accord de l'utilisateur.
@MainActor final class ModeleMaj: ObservableObject {
    enum Etat: Equatable { case repos, proposee(MiseAJour), installation(MiseAJour, Double), message(String, String) }
    @Published var etat = Etat.repos
    private var travail: Task<Void, Never>?
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    /// À l'ouverture, un échec reste silencieux : on peut très bien travailler sans réseau.
    func chercher(demandee: Bool) {
        guard etat == .repos, travail == nil else { return }
        travail = Task {
            defer { travail = nil }
            do {
                if let n = try await MiseAJour.chercher(actuelle: version) { etat = .proposee(n) }
                else if demandee { etat = .message("Mapaqui est à jour", "Tu as la dernière version, la \(version).") }
            } catch { if demandee { etat = .message("Recherche impossible", error.localizedDescription) } }
        }
    }

    func installer(_ n: MiseAJour) {
        etat = .installation(n, 0)
        let app = Bundle.main.bundleURL, cible = MiseAJour.cible(app)
        travail = Task {
            defer { travail = nil }
            do {
                try await n.installer(cible: cible, identifiant: Bundle.main.bundleIdentifier ?? "") { p in
                    Task { @MainActor [weak self] in if let self, case .installation(let v, let q) = self.etat, p > q { self.etat = .installation(v, p) } }
                }
                try MiseAJour.relancer(cible)
                etat = .repos // une feuille ouverte empêcherait de quitter
                try? await Task.sleep(for: .milliseconds(400))
                NSApp.terminate(nil)
            } catch is CancellationError { etat = .repos }
            catch let e as URLError where e.code == .cancelled { etat = .repos }
            catch { etat = .message("La mise à jour n'a pas abouti", error.localizedDescription) }
        }
    }
    func annuler() { travail?.cancel() }
}

struct FenetreMaj: ViewModifier {
    @ObservedObject var maj: ModeleMaj
    private var proposee: MiseAJour? { if case .proposee(let n) = maj.etat { n } else { nil } }
    private var message: (String, String)? { if case .message(let t, let d) = maj.etat { (t, d) } else { nil } }
    private var enCours: Bool { if case .installation = maj.etat { true } else { false } }

    func body(content: Content) -> some View {
        content
            .alert("Mapaqui \(proposee?.version ?? "") est disponible", isPresented: .init(get: { proposee != nil }, set: { if !$0, proposee != nil { maj.etat = .repos } }), presenting: proposee) { n in
                Button("Mettre à jour") { maj.installer(n) }.keyboardShortcut(.defaultAction)
                Button("Voir les nouveautés") { NSWorkspace.shared.open(MiseAJour.page) }
                Button("Plus tard", role: .cancel) {}
            } message: { n in
                Text("Tu as la version \(maj.version). Le téléchargement fait \(n.octets.formatted(.byteCount(style: .file))), puis Mapaqui se rouvre. Tes cartes et tes réglages sont gardés.")
            }
            .background { // une vue ne porte qu'une alerte à la fois sans risque
                Color.clear.alert(message?.0 ?? "", isPresented: .init(get: { message != nil }, set: { if !$0, message != nil { maj.etat = .repos } }), presenting: message) { _ in
                    Button("OK") {}
                } message: { Text($0.1) }
            }
            .sheet(isPresented: .constant(enCours)) {
                VStack(alignment: .leading, spacing: 14) {
                    if case .installation(let n, let p) = maj.etat {
                        Text(p < 1 ? "Téléchargement de Mapaqui \(n.version)" : "Installation de Mapaqui \(n.version)").font(.headline)
                        if p < 1 { ProgressView(value: p) } else { ProgressView().progressViewStyle(.linear) }
                        HStack {
                            Text("Mapaqui se rouvrira toute seule.").font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Button("Annuler") { maj.annuler() }.keyboardShortcut(.cancelAction)
                        }
                    }
                }.padding(22).frame(width: 400).interactiveDismissDisabled()
            }
    }
}
