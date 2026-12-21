import SwiftUI
import MapKit
import TopoCore

struct Ecran: View {
    @EnvironmentObject var m: Modele
    static let largeur: CGFloat = 348

    var body: some View {
        HStack(spacing: 0) {
            Panneau()
                .frame(width: Self.largeur)
                .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            ZStack(alignment: .top) {
                CarteZone()
                HStack(alignment: .top, spacing: 10) {
                    Recherche().frame(maxWidth: 380)
                    Spacer(minLength: 0)
                    if m.onglet == .carte { Button { m.cadreIci() } label: { Label("Cadre ici", systemImage: "viewfinder") }
                        .help("Placer la zone au milieu de la carte affichée").disabled(m.occupe)
                        .buttonStyle(Pastille()).opacity(m.region == nil ? 1 : 0).disabled(m.region != nil) }
                    Menu {
                        Picker("Fond de carte", selection: $m.fond) { ForEach(Modele.Fond.allCases) { Text($0.detail).tag($0) } }.pickerStyle(.inline)
                        Picker("Itinéraires balisés par-dessus", selection: $m.balisage) {
                            Text("Aucun").tag(Modele.Balisage?.none)
                            ForEach(Modele.Balisage.allCases) { Text($0.rawValue).tag(Modele.Balisage?.some($0)) }
                        }.pickerStyle(.inline)
                    } label: { Label("Fond : \(m.fond.rawValue)", systemImage: "square.3.layers.3d") }
                        .menuStyle(.button).buttonStyle(Pastille()).fixedSize().help("Choisir la carte affichée")
                }
                .padding(12)
                if m.onglet == .carte { EtiquetteZone().frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 16) }
                let credits = [m.fond.credit, m.balisage.map { _ in "Itinéraires © Waymarked Trails (CC-BY-SA)" }].compactMap { $0 }
                if !credits.isEmpty {
                    Text(credits.joined(separator: "  ·  ")).font(.caption2).foregroundStyle(.black.opacity(0.75))
                        .padding(.horizontal, 6).padding(.vertical, 2).background(.white.opacity(0.75), in: .rect(cornerRadius: 4))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(6).allowsHitTesting(false)
                }
            }
        }
        .ignoresSafeArea()
        .alert("Un problème est survenu", isPresented: .init(get: { m.alerte != nil && !m.gestion }, set: { if !$0 { m.alerte = nil } })) {
            Button("OK") {}
        } message: { Text(m.alerte ?? "") }
    }
}

struct Pastille: ButtonStyle {
    @Environment(\.isEnabled) private var actif
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.callout.weight(.medium)).padding(.horizontal, 12).frame(height: 34)
            .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle()).opacity(c.isPressed ? 0.6 : actif ? 1 : 0.5)
    }
}

struct Recherche: View {
    @EnvironmentObject var m: Modele
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Chercher une commune, un sommet…", text: $m.recherche)
                    .textFieldStyle(.plain)
                    .onChange(of: m.recherche) { m.chercher() }
                    .onSubmit { if let r = m.resultats.first { m.choisir(r) } }
                if !m.recherche.isEmpty {
                    Button { m.recherche = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).accessibilityLabel("Effacer la recherche")
                }
            }
            .padding(.horizontal, 12).frame(height: 34)
            if !m.resultats.isEmpty {
                Divider()
                ForEach(Array(m.resultats.enumerated()), id: \.offset) { _, r in
                    Button { m.choisir(r) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.name ?? "Lieu").fontWeight(.medium)
                            Text(r.placemark.title ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 6).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }
        }
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .disabled(m.occupe && m.onglet == .carte)
    }
}

struct EtiquetteZone: View {
    @EnvironmentObject var m: Modele
    var body: some View {
        HStack(spacing: 8) {
            if m.tropGrande { Image(systemName: "exclamationmark.triangle.fill") }
            Text(m.region.map { $0.nom } ?? (m.tropGrande
                 ? "Zone trop grande : \(Int(m.zone.surfaceKm2)) km², \(Int(Zone.surfaceMax)) km² au maximum"
                 : "\(nombre(m.zone.largeurKm)) × \(nombre(m.zone.hauteurKm)) km  ·  \(Int(m.zone.surfaceKm2)) km²"))
                .monospacedDigit()
        }
        .font(.callout.weight(.semibold)).foregroundStyle(m.tropGrande ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background { if m.tropGrande { Capsule().fill(.red) } else { Capsule().fill(.thickMaterial) } }
    }
    private func nombre(_ d: Double) -> String { d.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_FR"))) }
}
