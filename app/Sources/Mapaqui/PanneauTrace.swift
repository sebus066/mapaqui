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
            if t.trace.points.count > 1 { Bilan() }
            VStack(alignment: .leading, spacing: 10) {
                Text("Fichiers").font(.headline)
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
                valeur(duree(t.trace.temps(t.activite).last ?? 0), "Durée estimée")
            }
            if den != nil { Profil() }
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
        let e = p.compactMap(\.ele), bas = (e.min() ?? 0), haut = max(e.max() ?? 0, bas + 40), marge = (haut - bas) * 0.1
        VStack(alignment: .leading, spacing: 4) {
            Chart {
                ForEach(idx, id: \.self) { i in
                    AreaMark(x: .value("Distance", c[i] / 1000), yStart: .value("Bas", bas - marge), yEnd: .value("Altitude", p[i].ele ?? 0)).foregroundStyle(Color.accentColor.opacity(0.18))
                    LineMark(x: .value("Distance", c[i] / 1000), y: .value("Altitude", p[i].ele ?? 0)).foregroundStyle(Color.accentColor).lineStyle(.init(lineWidth: 2))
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
