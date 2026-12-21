import SwiftUI
import Charts
import TopoCore

private let fr = Locale(identifier: "fr_FR")
func km(_ m: Double) -> String { (m / 1000).formatted(.number.precision(.fractionLength(m < 100_000 ? 1 : 0)).locale(fr)) + " km" }
private func duree(_ s: Double) -> String { let m = Int((s / 60).rounded()); return m < 60 ? "\(m) min" : "\(m / 60) h " + String(format: "%02d", m % 60) }

struct PanneauTrace: View {
    @EnvironmentObject var m: Modele
    @EnvironmentObject var t: ModeleTrace

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Nom du tracé").font(.headline)
                TextField("Nom affiché sur l'appareil", text: $t.nom).textFieldStyle(.roundedBorder).controlSize(.large)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Dessiner").font(.headline)
                Picker("Activité", selection: $t.activite) { ForEach(Activite.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                Picker("Entre deux points", selection: $t.suivi) { ForEach(ModeleTrace.Suivi.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                if t.calcul { // à la place de l'aide : les boutons ne bougent pas
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Calcul du chemin…"); Spacer(); Button("Arrêter") { t.arreter() }.controlSize(.small) }.frame(height: 32)
                } else { Text(aide).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(minHeight: 32, alignment: .topLeading) }
                if let r = t.remarque { Label(r, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 6) {
                    outil("Annuler", "arrow.uturn.backward", t.peutAnnuler) { t.annuler() }
                    outil("Rétablir", "arrow.uturn.forward", t.peutRetablir) { t.retablir() }
                    outil("Effacer", "trash", !t.vide && !t.calcul) { t.effacer() }
                }
                HStack(spacing: 6) {
                    outil("Boucler", "arrow.triangle.capsulepath", t.pret && !t.enBoucle) { t.fermer() }.help("Revenir au départ, par un autre chemin si possible")
                    outil("Aller-retour", "arrow.left.arrow.right", t.pret && !t.enBoucle) { t.allerRetour() }.help("Revenir par le même chemin")
                    outil("Inverser", "arrow.up.arrow.down", t.pret) { t.inverser() }.help("Parcourir dans l'autre sens")
                }
            }
            Boucle()
            if t.trace.points.count > 1 { Bilan() }
            VStack(alignment: .leading, spacing: 10) {
                Text("Mes tracés").font(.headline)
                HStack(spacing: 6) {
                    outil(t.sauve ? "Enregistré" : "Enregistrer", t.sauve ? "checkmark" : "tray.and.arrow.down", t.pret && !t.sauve) { t.enregistrer() }
                        .help("Ranger ce tracé sur le Mac, pour le retrouver plus tard")
                    outil("Ouvrir…", "list.bullet", !t.calcul) { t.bibliotheque = true }.help("Les tracés rangés sur le Mac")
                }
                HStack(spacing: 6) {
                    outil("Importer", "square.and.arrow.down", !t.calcul) { t.importer() }.help("Ouvrir un tracé GPX ou FIT")
                    Menu {
                        Button("GPX, pour les autres applications") { t.exporter("gpx") }
                        Button("FIT, pour Garmin") { t.exporter("fit") }
                    } label: { Label("Exporter", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                        .disabled(!t.pret)
                }
            }
        }
        .sheet(isPresented: $t.bibliotheque) { MesTraces() }
        .alert("Un problème est survenu", isPresented: .init(get: { t.alerte != nil }, set: { if !$0 { t.alerte = nil } })) { Button("OK") {} } message: { Text(t.alerte ?? "") }
    }

    private var aide: String {
        t.vide ? "Clique sur la carte pour poser le départ."
            : t.etat.etapes.count == 1 && t.activite == .route ? "Clique plus loin : le tracé reste sur le goudron et les pistes cyclables."
            : t.etat.etapes.count == 1 && t.activite == .vtt ? "Clique plus loin : le tracé préfère les pistes et les sentiers."
            : t.etat.etapes.count == 1 ? "Clique plus loin pour poser le point suivant."
            : "Clique pour continuer. Glisse un point pour le déplacer, clic droit pour le supprimer."
    }
    private func outil(_ n: String, _ i: String, _ actif: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Label(n, systemImage: i).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity) }.disabled(!actif)
    }
}

/// Distance, dénivelé, durée et profil d'altitude.
private struct Bilan: View {
    @EnvironmentObject var t: ModeleTrace
    var body: some View {
        let den = t.trace.denivele
        VStack(alignment: .leading, spacing: 12) {
            Text("Profil").font(.headline)
            HStack(alignment: .top, spacing: 0) {
                valeur(km(t.trace.distance), "Distance")
                valeur(den.map { "\(Int($0.montee.rounded())) m" } ?? "–", "Montée")
                valeur(den.map { "\(Int($0.descente.rounded())) m" } ?? "–", "Descente")
                valeur(duree(t.trace.temps(t.allure).last ?? 0), "Durée estimée")
            }
            Rythme()
            if den != nil {
                Profil()
                Toggle("Pentes en couleur", isOn: $t.pentes).toggleStyle(.switch).controlSize(.small)
                if t.pentes { Legende() }
            }
        }
    }
    private func valeur(_ v: String, _ n: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.callout.weight(.semibold)).monospacedDigit()
            Text(n).font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

private struct Profil: View {
    @EnvironmentObject var t: ModeleTrace
    var body: some View {
        let p = t.trace.points, c = t.cumul
        let pas = max(1, p.count / 300), idx = Array(stride(from: 0, to: p.count, by: pas)) + (p.count % pas == 1 || pas == 1 ? [] : [p.count - 1])
        let pentes = t.pentes ? t.trace.pentes : nil
        let e = p.compactMap(\.ele), bas = (e.min() ?? 0), haut = max(e.max() ?? 0, bas + 40), marge = (haut - bas) * 0.1
        VStack(alignment: .leading, spacing: 4) {
            Chart {
                ForEach(idx, id: \.self) { i in
                    AreaMark(x: .value("Distance", c[i] / 1000), yStart: .value("Bas", bas - marge), yEnd: .value("Altitude", p[i].ele ?? 0)).foregroundStyle(Color.accentColor.opacity(0.18))
                    if pentes == nil { LineMark(x: .value("Distance", c[i] / 1000), y: .value("Altitude", p[i].ele ?? 0)).foregroundStyle(Color.accentColor).lineStyle(.init(lineWidth: 2)) }
                }
                if let pentes {
                    ForEach(Array(zip(idx, idx.dropFirst())), id: \.0) { i, j in
                        let k = Trace.classe(pente: pentes[(i + j) / 2])
                        ForEach([i, j], id: \.self) { x in
                            LineMark(x: .value("Distance", c[x] / 1000), y: .value("Altitude", p[x].ele ?? 0), series: .value("Morceau", i))
                                .foregroundStyle(couleur(Trace.couleursPentes[k])).lineStyle(.init(lineWidth: 2.5))
                        }
                    }
                }
                if let s = t.survol, p.indices.contains(s) {
                    RuleMark(x: .value("Distance", c[s] / 1000)).foregroundStyle(.secondary)
                    PointMark(x: .value("Distance", c[s] / 1000), y: .value("Altitude", p[s].ele ?? 0)).foregroundStyle(Color.accentColor)
                }
            }
            .chartYScale(domain: (bas - marge)...(haut + marge)).chartXScale(domain: 0...max(0.1, (c.last ?? 0) / 1000))
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in AxisGridLine(); AxisValueLabel { if let y = v.as(Double.self) { Text("\(Int(y)) m") } } } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in AxisGridLine(); AxisValueLabel { if let x = v.as(Double.self) { Text(x.formatted(.number.precision(.fractionLength(0...1)).locale(fr)) + " km") } } } }
            .chartOverlay { proxy in
                GeometryReader { g in
                    Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { h in
                        guard case .active(let q) = h, let f = proxy.plotFrame, let x: Double = proxy.value(atX: q.x - g[f].minX) else { t.survol = nil; return }
                        let d = x * 1000
                        t.survol = c.firstIndex { $0 >= d } ?? c.indices.last
                    }
                }
            }
            .frame(height: 130).accessibilityLabel("Profil d'altitude, de \(Int(bas)) à \(Int(e.max() ?? 0)) mètres")
            Text(t.survol.flatMap { p.indices.contains($0) ? "À \(km(c[$0])) : \(Int(p[$0].ele ?? 0)) m d'altitude" : nil } ?? "Altitude de \(Int(bas)) à \(Int(e.max() ?? 0)) m")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

struct ActionTrace: View {
    @EnvironmentObject var m: Modele
    @EnvironmentObject var t: ModeleTrace
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if case .transfert(let n, let p) = m.phase {
                HStack { Text(n).fontWeight(.semibold); Spacer(); Text("\(Int(p * 100)) %").monospacedDigit().foregroundStyle(.secondary) }
                ProgressView(value: min(max(p, 0), 1))
                Text("Ne débranche pas le câble").font(.caption).foregroundStyle(.secondary)
            } else {
                if t.envoye { note("checkmark.circle.fill", .green, "Tracé envoyé. Débranche l'appareil : il le range dans ses parcours.") }
                else if m.etatMontre?.marque == .polar { note("info.circle.fill", .secondary, "Pour une Polar, exporte en GPX puis importe le fichier sur le site Polar Flow.") }
                else if m.occupe { note("hourglass", .secondary, "Une carte est en cours. L'envoi sera possible ensuite.") }
                Button { t.envoyer(m) } label: { Label("Envoyer \(m.appareil.a)", systemImage: "arrow.down.to.line").fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 4) }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(!t.pret || !m.peutEnvoyerTrace || t.envoye)
            }
        }
    }
    private func note(_ i: String, _ c: Color, _ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) { Image(systemName: i).foregroundStyle(c); Text(s).font(.callout).fixedSize(horizontal: false, vertical: true) }
    }
}

func couleur(_ hex: String) -> Color {
    let v = Int(hex.dropFirst(), radix: 16) ?? 0
    return Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
}

private struct Legende: View {
    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<5, id: \.self) { k in
                HStack(spacing: 4) { Capsule().fill(couleur(Trace.couleursPentes[k])).frame(width: 12, height: 5); Text(["< 5 %", "5-10", "10-15", "15-20", "> 20 %"][k]) }
            }
        }
        .font(.caption2).foregroundStyle(.secondary).accessibilityElement().accessibilityLabel("Pentes : vert moins de 5 %, jaune 5 à 10, orange 10 à 15, rouge 15 à 20, bordeaux plus de 20 %")
    }
}

/// Vitesse sur le plat et en montée, pour une durée qui colle à l'utilisateur.
private struct Rythme: View {
    @EnvironmentObject var t: ModeleTrace
    @State private var ouvert = false
    var body: some View {
        HStack(spacing: 4) {
            Text(t.allurePerso ? "Ton rythme : \(nombre(t.allure.plat)) km/h sur le plat, \(Int(t.allure.montee)) m de montée par heure" : "Rythme moyen \(t.activite == .pied ? "d'un randonneur" : "d'un cycliste")")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Mon rythme…") { ouvert = true }.buttonStyle(.link).font(.caption)
                .popover(isPresented: $ouvert, arrowEdge: .trailing) {
                    Form {
                        Section {
                            LabeledContent("Sur le plat") {
                                HStack { TextField("", value: $t.allure.plat, format: .number.precision(.fractionLength(0...1)).locale(Locale(identifier: "fr_FR"))).frame(width: 56).multilineTextAlignment(.trailing)
                                    Stepper("", value: $t.allure.plat, in: 1...60, step: t.activite == .pied ? 0.5 : 1).labelsHidden(); Text("km/h") }
                            }
                            LabeledContent("En montée") {
                                HStack { TextField("", value: $t.allure.montee, format: .number).frame(width: 56).multilineTextAlignment(.trailing)
                                    Stepper("", value: $t.allure.montee, in: 100...2000, step: 50).labelsHidden(); Text("m/h") }
                            }
                        } footer: {
                            Text("La durée ajoute le temps de montée au temps sur le plat. L'appareil s'en sert aussi pour son partenaire virtuel.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        HStack { Spacer(); Button("Revenir au rythme moyen") { t.allureParDefaut() }.disabled(!t.allurePerso) }
                    }
                    .formStyle(.grouped).frame(width: 340)
                }
        }
    }
    private func nombre(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "fr_FR"))) }
}

/// Boucle de la longueur voulue, à partir du départ posé sur la carte.
private struct Boucle: View {
    @EnvironmentObject var t: ModeleTrace
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Boucle automatique").font(.headline)
            HStack(spacing: 8) {
                Text("Longueur")
                TextField("", value: $t.longueurBoucle, format: .number).frame(width: 48).multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder)
                Stepper("", value: $t.longueurBoucle, in: 2...t.activite.boucle.max, step: t.activite == .pied ? 1 : 5).labelsHidden()
                Text("km")
                Spacer()
                Button(t.boucleAffichee == nil ? "Proposer" : "Une autre") { t.proposerBoucle(autre: t.boucleAffichee != nil) }
                    .disabled(t.calcul || t.vide).help(t.boucleAffichee == nil ? "Calculer une boucle depuis le départ" : "Essayer une autre direction")
            }
            Text(t.vide ? "Clique sur la carte pour poser le départ, puis demande une boucle."
                 : t.boucleAffichee.map { "Boucle vers \(ModeleTrace.direction($0)), \(km(t.trace.distance)). Tu peux encore la modifier sur la carte." }
                 ?? "Part du premier point du tracé et remplace le reste. « Annuler » le rend.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Tracés rangés sur le Mac.
private struct MesTraces: View {
    @EnvironmentObject var t: ModeleTrace
    @Environment(\.dismiss) private var fermer
    @State private var aOublier: TraceGardee?
    var body: some View {
        VStack(spacing: 0) {
            Text("Mes tracés").font(.title2.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading).padding(20)
            Divider()
            if t.mesTraces.isEmpty {
                ContentUnavailableView("Aucun tracé rangé", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                       description: Text("Dessine ou importe un tracé, puis clique sur « Enregistrer » pour le retrouver ici."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 6) { ForEach(t.mesTraces) { ligne($0) } }.padding(20)
                }
            }
            Divider()
            HStack { Spacer(); Button("Fermer") { fermer() }.keyboardShortcut(.cancelAction) }.controlSize(.large).padding(16)
        }
        .frame(width: 520, height: 480)
        .confirmationDialog("Supprimer « \(aOublier?.nom ?? "") » ?", isPresented: .init(get: { aOublier != nil }, set: { if !$0 { aOublier = nil } })) {
            Button("Supprimer le tracé", role: .destructive) { if let g = aOublier { t.oublier(g) } }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Il sera effacé du Mac. Les copies déjà envoyées sur un appareil ne changent pas.") }
    }
    private func ligne(_ g: TraceGardee) -> some View {
        let fr = Locale(identifier: "fr_FR")
        let details = [km(g.distance), g.montee.map { "\(Int($0.rounded())) m de montée" }, g.activite.rawValue, g.date.formatted(.dateTime.day().month(.abbreviated).year().locale(fr))].compactMap { $0 }
        return HStack(spacing: 10) {
            Image(systemName: g.activite == .pied ? "figure.hiking" : "bicycle").foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(g.nom).lineLimit(1).truncationMode(.middle)
                Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Ouvrir") { t.ouvrir(g) }
            Button { aOublier = g } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Supprimer ce tracé du Mac").accessibilityLabel("Supprimer \(g.nom)")
        }
        .padding(.vertical, 7).padding(.horizontal, 10)
        .background(g.id == t.etat.garde ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.35)), in: .rect(cornerRadius: 8))
        .contentShape(.rect).onTapGesture(count: 2) { t.ouvrir(g) }
    }
}
