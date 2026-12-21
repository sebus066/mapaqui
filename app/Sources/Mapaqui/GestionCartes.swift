import SwiftUI
import UniformTypeIdentifiers
import TopoCore

/// Cartes et tracés présents sur la montre : sauvegarde, suppression, ajout.
struct GestionCartes: View {
    @EnvironmentObject var m: Modele
    @Environment(\.dismiss) private var fermer
    @State private var choix: Set<String> = []
    @State private var confirmer = false
    @State private var onglet = Onglet.cartes
    enum Onglet: String, CaseIterable, Identifiable { case cartes = "Cartes", traces = "Tracés"; var id: String { rawValue } }
    private var surTraces: Bool { onglet == .traces && m.etatMontre?.marque == .garmin }

    var body: some View {
        VStack(spacing: 0) {
            if let e = m.etatMontre {
                entete(e).padding(20)
                if e.marque == .garmin {
                    Picker("Afficher", selection: $onglet) { ForEach(Onglet.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 240).padding(.bottom, 14)
                }
                Divider()
                if surTraces { TracesMontre() } else { ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        let ajoutees = e.cartes.filter { e.marque == .garmin ? $0.modifiable : true }.sorted { $0.octets > $1.octets }
                        let fonds = e.cartes.filter { e.marque == .garmin && !$0.modifiable }.sorted { $0.octets > $1.octets }
                        groupe(e.marque == .polar ? "Fichiers de la montre" : "Cartes ajoutées", ajoutees, vide: "Aucune carte ajoutée sur cet appareil.")
                        if !fonds.isEmpty { groupe("Fonds Garmin d'origine, protégés", fonds, vide: "") }
                    }
                    .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                } }
            } else {
                ContentUnavailableView("Aucun appareil branché", systemImage: "cable.connector.slash", description: Text("Branche ta montre ou ton GPS vélo avec son câble USB pour gérer ses cartes et ses tracés."))
            }
            if !surTraces { Divider(); pied.padding(16) }
        }
        .onAppear { if m.onglet == .trace { onglet = .traces } }
        .frame(width: 560, height: 540)
        .confirmationDialog(question, isPresented: $confirmer) {
            Button(selection.count == 1 ? "Supprimer la carte" : "Supprimer les \(selection.count) cartes", role: .destructive) { m.supprimer(selection); choix = [] }
            Button("Annuler", role: .cancel) {}
        } message: { Text(avertissement) }
        .alert("Un problème est survenu", isPresented: .init(get: { m.alerte != nil }, set: { if !$0 { m.alerte = nil } })) { Button("OK") {} } message: { Text(m.alerte ?? "") }
    }

    private var selection: [CarteMontre] { m.etatMontre?.cartes.filter { choix.contains($0.id) && $0.modifiable } ?? [] }
    private var question: String { selection.count == 1 ? "Supprimer « \(selection[0].titre) » \(m.appareil.de) ?" : "Supprimer \(selection.count) cartes \(m.appareil.de) ?" }
    private var avertissement: String {
        let noms = selection.count > 1 ? selection.map(\.titre).joined(separator: ", ") + ". " : ""
        let ailleurs = selection.contains { !$0.creeeIci }
        return noms + "Cette suppression est définitive. " + (ailleurs
            ? "Mapaqui ne peut pas recréer les cartes venues d'ailleurs : enregistre-les d'abord sur le Mac si tu veux les garder."
            : "Tu pourras recréer ces cartes avec Mapaqui.")
    }

    private func entete(_ e: EtatMontre) -> some View {
        let total = Double(max(1, e.capacite)), cartes = Double(e.cartes.map(\.octets).reduce(0, +)), autre = max(0, total - Double(e.libre) - cartes)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(e.modele).font(.title2.weight(.semibold))
                Spacer()
                Text("\(taille(e.libre)) libres sur \(taille(e.capacite))").foregroundStyle(.secondary)
            }
            GeometryReader { g in
                HStack(spacing: 1) {
                    Rectangle().fill(.tint).frame(width: g.size.width * min(1, cartes / total))
                    Rectangle().fill(.secondary).frame(width: g.size.width * min(1, autre / total))
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(height: 12).clipShape(.capsule)
            .accessibilityElement().accessibilityLabel("Cartes : \(taille(Int64(cartes))). Autres données : \(taille(Int64(autre))).")
            HStack(spacing: 16) {
                Label { Text("Cartes \(taille(Int64(cartes)))") } icon: { Circle().fill(.tint).frame(width: 8) }
                Label { Text("Autres données \(taille(Int64(autre)))") } icon: { Circle().fill(.secondary).frame(width: 8) }
            }
            .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func groupe(_ t: String, _ c: [CarteMontre], vide: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t).font(.headline)
            if c.isEmpty { Text(vide).foregroundStyle(.secondary).padding(.vertical, 8) }
            ForEach(c) { ligne($0) }
        }
    }

    private func ligne(_ c: CarteMontre) -> some View {
        let libre = c.modifiable && m.etatMontre?.marque == .garmin, fiche = libre ? m.fiches[c.fichier] : nil
        return HStack(spacing: 10) {
            if libre {
                Toggle("Sélectionner \(c.titre)", isOn: .init(get: { choix.contains(c.id) }, set: { if $0 { choix.insert(c.id) } else { choix.remove(c.id) } }))
                    .labelsHidden().toggleStyle(.checkbox)
            } else {
                Image(systemName: m.etatMontre?.marque == .polar ? "map" : "lock.fill").foregroundStyle(.secondary).frame(width: 16)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(c.titre).lineLimit(1).truncationMode(.middle)
                if let f = fiche, f.ancienne() {
                    Text("Données du \(jour(f.date)) : plus de six mois").font(.caption).foregroundStyle(.orange).lineLimit(1)
                } else {
                    Text(fiche.map { "Créée avec Mapaqui le \(jour($0.date))" } ?? (c.creeeIci ? "Créée avec Mapaqui" : c.fichier)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            if let f = fiche {
                Button { m.refaire(f) } label: { Label("Refaire", systemImage: "arrow.clockwise") }
                    .controlSize(.small).buttonStyle(f.ancienne() ? AnyPrimitiveButtonStyle(.borderedProminent) : AnyPrimitiveButtonStyle(.bordered)).disabled(m.occupe)
                    .help("Refaire cette carte avec les mêmes réglages et les données du jour, puis la remplacer sur l'appareil")
            }
            Text(taille(c.octets)).monospacedDigit().foregroundStyle(.secondary)
            if libre {
                Button { sauvegarder(c) } label: { Image(systemName: "square.and.arrow.down") }
                    .buttonStyle(.borderless).help("Enregistrer une copie sur le Mac").accessibilityLabel("Enregistrer \(c.titre) sur le Mac")
            }
        }
        .padding(.vertical, 7).padding(.horizontal, 10)
        .background(choix.contains(c.id) ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.35)), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onTapGesture { if libre, !m.occupe { if !choix.insert(c.id).inserted { choix.remove(c.id) } } }
        .disabled(m.occupe)
    }

    @ViewBuilder private var pied: some View {
        if case .transfert = m.phase { Avancement() } else {
            HStack {
                if m.etatMontre?.marque == .garmin { Button("Ajouter un fichier…") { ajouter() }.disabled(m.occupe).help("Envoyer une carte .img déjà présente sur le Mac") }
                Spacer()
                Button("Fermer") { fermer() }.keyboardShortcut(.cancelAction)
                Button(selection.isEmpty ? "Supprimer" : "Supprimer, libère \(taille(selection.map(\.octets).reduce(0, +)))", role: .destructive) { confirmer = true }
                    .disabled(selection.isEmpty || m.occupe).tint(.red).buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
    }

    private func sauvegarder(_ c: CarteMontre) {
        let p = NSSavePanel()
        p.nameFieldStringValue = c.fichier; p.directoryURL = .downloadsDirectory
        p.message = "Où enregistrer la copie de « \(c.titre) » ?"; p.prompt = "Enregistrer"
        if p.runModal() == .OK, let u = p.url { m.sauvegarder(c, vers: u) }
    }

    private func ajouter() {
        let p = NSOpenPanel()
        p.message = "Choisis une carte Garmin (.img)"; p.prompt = "Envoyer"; p.directoryURL = .downloadsDirectory
        if let t = UTType(filenameExtension: "img") { p.allowedContentTypes = [t] }
        if p.runModal() == .OK, let u = p.url { m.ajouter(u) }
    }
}

private func jour(_ d: Date) -> String { d.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "fr_FR"))) }

/// Pour choisir le style d'un bouton selon une condition.
struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle {
    private let f: (Configuration) -> AnyView
    init<S: PrimitiveButtonStyle>(_ s: S) { f = { AnyView(s.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { f(configuration) }
}
