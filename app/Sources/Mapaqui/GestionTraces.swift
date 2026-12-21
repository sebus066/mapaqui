import SwiftUI
import UniformTypeIdentifiers
import TopoCore

/// Avancement d'un échange avec l'appareil, en bas de la fenêtre « Gérer ».
struct Avancement: View {
    @EnvironmentObject var m: Modele
    var body: some View {
        if case .transfert(let t, let p) = m.phase {
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text(t).fontWeight(.medium).lineLimit(1); Spacer(); Text(p, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(.secondary) }
                ProgressView(value: min(max(p, 0), 1))
                Text("Ne débranche pas le câble" + (m.restant.map { "  ·  \($0)" } ?? "")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Parcours présents sur la montre : ouverture, sauvegarde, suppression, ajout.
struct TracesMontre: View {
    @EnvironmentObject var m: Modele
    @Environment(\.dismiss) private var fermer
    @State private var choix: Set<String> = []
    @State private var confirmer = false

    private var liste: [TraceMontre] { if case .prete(let l) = m.traces { l } else { [] } }
    private var selection: [TraceMontre] { liste.filter { choix.contains($0.id) && $0.supprimable } }

    var body: some View {
        VStack(spacing: 0) {
            contenu.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            pied.padding(16)
        }
        .confirmationDialog(selection.count == 1 ? "Supprimer « \(selection[0].nom) » \(m.appareil.de) ?" : "Supprimer \(selection.count) tracés \(m.appareil.de) ?", isPresented: $confirmer) {
            Button(selection.count == 1 ? "Supprimer le tracé" : "Supprimer les \(selection.count) tracés", role: .destructive) { m.supprimer(selection); choix = [] }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text((selection.count > 1 ? selection.map(\.nom).joined(separator: ", ") + ". " : "")
                + "Cette suppression est définitive : enregistre d'abord une copie sur le Mac si tu veux garder le tracé. S'il est aussi dans Garmin Connect, il peut revenir à la prochaine synchronisation.")
        }
    }

    @ViewBuilder private var contenu: some View {
        switch m.traces {
        case .lecture(let p):
            VStack(spacing: 10) { ProgressView(value: min(max(p, 0), 1)).frame(width: 220); Text("Lecture des tracés \(m.appareil.de)").foregroundStyle(.secondary) }
        case .souci(let s):
            ContentUnavailableView { Label("Tracés illisibles", systemImage: "exclamationmark.triangle") } description: { Text(s) } actions: { Button("Réessayer") { m.lireTraces() } }
        case .prete(let l) where l.isEmpty:
            ContentUnavailableView("Aucun tracé", systemImage: "point.topleft.down.to.point.bottomright.curvepath", description: Text("Dessine un tracé dans l'onglet Tracé, ou ajoute un fichier GPX ou FIT."))
        case .prete(let l):
            let attente = l.filter(\.enAttente), ranges = l.filter { !$0.enAttente }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !attente.isEmpty { groupe("En attente, rangés quand tu débrancheras", attente) }
                    if !ranges.isEmpty { groupe("Parcours \(m.appareil.de)", ranges) }
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func groupe(_ t: String, _ l: [TraceMontre]) -> some View {
        VStack(alignment: .leading, spacing: 6) { Text(t).font(.headline); ForEach(l) { ligne($0) } }
    }

    private func detail(_ t: TraceMontre) -> String {
        guard let d = t.distance else { return "Lecture impossible  ·  \(t.fichier)" }
        return km(d) + (t.montee.map { "  ·  \(Int($0)) m de montée" } ?? "")
    }

    private func ligne(_ t: TraceMontre) -> some View {
        HStack(spacing: 10) {
            Toggle("Sélectionner \(t.nom)", isOn: .init(get: { choix.contains(t.id) }, set: { if $0 { choix.insert(t.id) } else { choix.remove(t.id) } }))
                .labelsHidden().toggleStyle(.checkbox).disabled(!t.supprimable)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.nom).lineLimit(1).truncationMode(.middle)
                Text(detail(t)).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if t.lisible { Button("Ouvrir") { m.ouvrir(t) }.controlSize(.small).help("Voir ou modifier ce tracé sur la carte") }
            if t.supprimable {
                Menu {
                    if t.lisible { Button("En GPX, pour une autre application…") { sauvegarder(t, "gpx") } }
                    Button("En FIT, le format Garmin…") { sauvegarder(t, "fit") }
                } label: { Image(systemName: "square.and.arrow.down") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Enregistrer une copie sur le Mac").accessibilityLabel("Enregistrer \(t.nom) sur le Mac")
            }
        }
        .padding(.vertical, 7).padding(.horizontal, 10)
        .background(choix.contains(t.id) ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.35)), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onTapGesture { if t.supprimable, !m.occupe { if !choix.insert(t.id).inserted { choix.remove(t.id) } } }
        .disabled(m.occupe)
    }

    @ViewBuilder private var pied: some View {
        if case .transfert = m.phase { Avancement() } else {
            HStack {
                Button("Ajouter un fichier…") { ajouter() }.disabled(!m.peutEnvoyerTrace).help("Envoyer un tracé GPX ou FIT déjà présent sur le Mac")
                Spacer()
                Button("Fermer") { fermer() }.keyboardShortcut(.cancelAction)
                Button(selection.count > 1 ? "Supprimer (\(selection.count))" : "Supprimer", role: .destructive) { confirmer = true }
                    .disabled(selection.isEmpty || m.occupe).tint(.red).buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
    }

    private func sauvegarder(_ t: TraceMontre, _ ext: String) {
        guard let c = t.copie else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = Fabrique.nomFichier(t.nom) + "." + ext; p.directoryURL = .downloadsDirectory
        p.allowedContentTypes = [UTType(filenameExtension: ext)].compactMap { $0 }
        p.message = "Où enregistrer la copie de « \(t.nom) » ?"; p.prompt = "Enregistrer"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try (ext == "gpx" ? Trace.lire(c).trace.gpx() : Data(contentsOf: c)).write(to: u, options: .atomic) }
        catch { m.alerte = "Le fichier n'a pas pu être enregistré : \(error.localizedDescription)" }
    }

    private func ajouter() {
        let p = NSOpenPanel()
        p.message = "Choisis un ou plusieurs tracés GPX ou FIT"; p.prompt = "Envoyer"; p.directoryURL = .downloadsDirectory
        p.allowedContentTypes = ModeleTrace.types; p.allowsMultipleSelection = true
        if p.runModal() == .OK, !p.urls.isEmpty { m.ajouterTraces(p.urls) }
    }
}
