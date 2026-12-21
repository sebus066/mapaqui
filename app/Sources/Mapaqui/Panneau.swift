import SwiftUI
import TopoCore

func taille(_ o: Int64) -> String { ByteCountFormatStyle(style: .file, locale: Locale(identifier: "fr_FR")).format(o) }

struct Panneau: View {
    @EnvironmentObject var m: Modele

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("Que faire", selection: $m.onglet) { ForEach(Modele.Onglet.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
                    if m.onglet == .trace { PanneauTrace() } else { Group {
                    Section_("Étendue") {
                        Picker("Étendue", selection: $m.etendue) { ForEach(Modele.Etendue.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented).labelsHidden()
                        if m.etendue == .region {
                            BoutonRegion()
                        }
                        InfoEtendue()
                    }
                    Section_("Nom de la carte") {
                        TextField("Nom affiché sur l'appareil", text: $m.nom).textFieldStyle(.roundedBorder).controlSize(.large)
                    }
                    Section_("Style") {
                        ApercuMontre(theme: m.theme, options: m.options).frame(width: 176, height: 176).frame(maxWidth: .infinity).padding(.vertical, 2)
                        HStack(spacing: 8) { ForEach(Theme.tous) { ChoixTheme(theme: $0) } }
                        Text(m.theme.resume).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                    Section_("Afficher sur la carte") {
                        VStack(spacing: 9) {
                            Ligne("Courbes de niveau", "mountain.2", $m.options.courbes)
                            if m.options.courbes {
                                Picker("Une courbe tous les", selection: $m.options.equidistance) {
                                    ForEach([10, 20, 50], id: \.self) { Text("\($0) m").tag($0) }
                                }
                                .pickerStyle(.segmented).padding(.leading, 28)
                            }
                        }
                        ChoixElements()
                    }
                    }.disabled(m.occupe) }
                }
                .padding(18).padding(.top, 24)
            }
            .scrollIndicators(.automatic)
            Divider()
            VStack(spacing: 14) { BlocMontre(); if m.onglet == .trace { ActionTrace() } else { BlocAction() } }.padding(16)
        }
    }
}

private struct InfoEtendue: View {
    @EnvironmentObject var m: Modele
    var body: some View {
        Group {
            if m.region == nil {
                Text("Déplace et redimensionne le cadre sur la carte.")
            } else if let e = m.etatRegion {
                if e.pretes {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Données du \((e.date ?? .now).formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "fr_FR")))) déjà sur ce Mac.")
                        Spacer()
                        Button("Actualiser") { m.rafraichirDonnees() }.buttonStyle(.link)
                            .help("Efface ces données pour retélécharger la version du jour")
                    }
                } else if e.tropGrande {
                    Text("Trop grand pour tenir sur un appareil Garmin. Choisis une de ses régions.").foregroundStyle(.red)
                } else if e.octetsATelecharger > 0 {
                    Text("\(taille(e.octetsATelecharger)) à télécharger, plus le relief." + (e.octetsATelecharger > 1_500_000_000 ? " Compte plusieurs heures la première fois ; tu peux continuer à utiliser le Mac." : ""))
                } else { Text("Taille inconnue : le serveur ne répond pas.") }
            } else { Text("Vérification des données…") }
        }
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct Section_<C: View>: View {
    let titre: String, contenu: C
    init(_ t: String, @ViewBuilder _ c: () -> C) { titre = t; contenu = c() }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { Text(titre).font(.headline); contenu }
    }
}

private struct Ligne: View {
    let texte: String, image: String
    @Binding var actif: Bool
    init(_ t: String, _ i: String, _ a: Binding<Bool>) { texte = t; image = i; _actif = a }
    var body: some View {
        Toggle(isOn: $actif) {
            HStack(spacing: 8) {
                Image(systemName: image).foregroundStyle(.secondary).frame(width: 20)
                Text(texte)
                Spacer()
            }
        }
        .toggleStyle(.switch).controlSize(.small)
    }
}

private struct ChoixTheme: View {
    @EnvironmentObject var m: Modele
    let theme: Theme
    private var choisi: Bool { m.theme == theme }
    var body: some View {
        Button { m.theme = theme } label: {
            VStack(spacing: 5) {
                Paysage(theme: theme, options: m.options)
                    .frame(width: 66, height: 46).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(choisi ? Color.accentColor : .primary.opacity(0.15), lineWidth: choisi ? 3 : 1))
                Text(theme.nom).font(.caption.weight(choisi ? .semibold : .regular))
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Style \(theme.nom)").accessibilityAddTraits(choisi ? .isSelected : [])
    }
}

private struct BlocMontre: View {
    @EnvironmentObject var m: Modele

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icone).font(.title2).foregroundStyle(teinte).frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(titre).fontWeight(.semibold)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if m.etatMontre != nil {
                Button("Gérer") { m.gestion = true }.controlSize(.small).help("Voir, sauvegarder et supprimer les cartes et les tracés \(m.appareil.de)")
            }
        }
        .accessibilityElement(children: .contain)
        .sheet(isPresented: $m.gestion) { GestionCartes().environmentObject(m) }
    }

    private var icone: String {
        switch m.liaison { case .presente(let e): e.appareil == .edge ? "bicycle" : e.appareil == .gps ? "location.circle" : "applewatch"; case .souci: "exclamationmark.triangle.fill"; default: "cable.connector.slash" }
    }
    private var teinte: Color { switch m.liaison { case .presente: .green; case .souci: .orange; default: .secondary } }
    private var titre: String {
        switch m.liaison {
        case .recherche: "Recherche d'un appareil…"
        case .absente: "Aucun appareil branché"
        case .presente(let e): e.modele
        case .souci: "Appareil indisponible"
        }
    }
    private var detail: String {
        switch m.liaison {
        case .recherche: "Un instant"
        case .absente: "Branche ta montre ou ton GPS vélo en USB"
        case .presente(let e): e.afficheDesCartes ? "En USB, \(taille(e.libre)) libres" : "Aucun fond Garmin trouvé : ce modèle n'affiche peut-être pas les cartes"
        case .souci(let s): s
        }
    }
}

private struct BlocAction: View {
    @EnvironmentObject var m: Modele

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if m.etatMontre?.marque == .polar, !m.occupe { polar }
            switch m.phase {
            case .reglage:
                bouton("Créer la carte", "map.fill", actif: m.peutCreer) { m.creer() }
            case .creation(let e, let p):
                avancement(e.titre, "Étape \((m.etapes.firstIndex(of: e) ?? 0) + 1) sur \(m.etapes.count)" + (m.restant.map { "  ·  \($0)" } ?? ""), p)
                Button("Annuler") { m.annuler() }.frame(maxWidth: .infinity)
            case .transfert(let t, let p):
                avancement(t, m.restant ?? "Ne débranche pas le câble", p)
            case .prete(let c):
                note("checkmark.circle.fill", .green, "Carte prête, \(taille(c.octets))", m.dejaPresente
                     ? "Une carte du même nom est déjà sur \(m.appareil.nom) : la nouvelle la remplacera."
                     : m.etatMontre == nil ? "Branche ta montre ou ton GPS vélo pour l'envoyer." : m.etatMontre?.marque == .polar ? "Cette carte est au format Garmin, une Polar ne peut pas la lire." : nil)
                bouton(m.dejaPresente ? "Remplacer sur \(m.appareil.nom)" : "Envoyer \(m.appareil.a)", "arrow.down.to.line", actif: m.peutEnvoyer) { m.envoyer() }
                Button("Afficher le fichier dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([c.fichier]) }
                    .buttonStyle(.link).frame(maxWidth: .infinity)
            case .envoi(_, let p):
                avancement("Envoi \(m.appareil.a)", "Ne débranche pas le câble" + (m.restant.map { "  ·  \($0)" } ?? ""), p)
            case .envoyee:
                note("checkmark.circle.fill", .green, "Carte copiée sur \(m.appareil.nom)", "Débranche l'appareil, puis active la carte dans ses réglages de carte."
                     + (m.autresCartes.isEmpty ? "" : " Si elle s'affiche mal, désactive les autres cartes de la même zone."))
                bouton("Créer une autre carte", "plus", actif: true) { m.recommencer() }
            case .erreur(let s):
                note("exclamationmark.triangle.fill", .orange, "La carte n'a pas été créée", s)
                bouton("Réessayer", "arrow.clockwise", actif: m.peutCreer) { m.creer() }
            }
        }
        .animation(.easeInOut(duration: 0.18), value: m.occupe)
    }

    private var polar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Les Polar n'acceptent que les cartes de Polar Flow. Télécharge-la sur leur site, puis envoie-la d'ici.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Ouvrir Polar Flow") { NSWorkspace.shared.open(URL(string: "https://flow.polar.com/maps")!) }
                Button("Envoyer un fichier…") {
                    let p = NSOpenPanel()
                    p.message = "Choisis la carte téléchargée depuis Polar Flow"; p.prompt = "Envoyer"
                    p.directoryURL = .downloadsDirectory
                    if p.runModal() == .OK, let u = p.url { m.envoyerPolar(u) }
                }
            }
        }
    }

    private func bouton(_ t: String, _ i: String, actif: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Label(t, systemImage: i).fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 4) }
            .buttonStyle(.borderedProminent).controlSize(.large).disabled(!actif)
    }

    private func note(_ i: String, _ c: Color, _ t: String, _ d: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: i).foregroundStyle(c)
            VStack(alignment: .leading, spacing: 2) {
                Text(t).fontWeight(.semibold)
                if let d { Text(d).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    private func avancement(_ t: String, _ d: String, _ p: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(t).fontWeight(.semibold); Spacer(); Text("\(Int(p * 100)) %").monospacedDigit().foregroundStyle(.secondary) }
            ProgressView(value: min(max(p, 0), 1))
            Text(d).font(.caption).foregroundStyle(.secondary)
        }
    }
}
