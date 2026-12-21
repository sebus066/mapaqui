import SwiftUI
import TopoCore

/// Bouton qui ouvre la liste des pays et régions du monde.
struct BoutonRegion: View {
    @EnvironmentObject var m: Modele
    @State private var ouvert = false

    var body: some View {
        Button { ouvert = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.region?.nom ?? "Choisir…").fontWeight(.medium).lineLimit(1)
                    if let r = m.region { Text(m.situation(r)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 11).padding(.vertical, 7)
            .contentShape(.rect)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pays ou région : \(m.region?.nom ?? "aucun")")
        .popover(isPresented: $ouvert, arrowEdge: .trailing) { ListeRegions(ouvert: $ouvert).environmentObject(m) }
    }
}

private struct ListeRegions: View {
    @EnvironmentObject var m: Modele
    @Binding var ouvert: Bool
    @State private var texte = ""
    @State private var deplies: Set<String> = []
    @FocusState private var saisie: Bool

    private static let continents = ["Europe", "Afrique", "Amérique du Nord", "Amérique centrale", "Amérique du Sud", "Asie", "Océanie", "Antarctique"]

    var body: some View {
        let enfants = Dictionary(grouping: m.regions) { $0.parent ?? "/" + ($0.continent ?? "") }
        VStack(spacing: 0) {
            TextField("Chercher un pays, une région…", text: $texte)
                .textFieldStyle(.roundedBorder).controlSize(.large).focused($saisie).padding(12)
                .onSubmit { if let r = trouves.first { choisir(r) } }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if texte.trimmingCharacters(in: .whitespaces).isEmpty {
                        let ici = m.regions.filter { m.pretes.contains($0.id) }
                        if !ici.isEmpty { titre("Déjà sur ce Mac"); ForEach(ici) { ligne($0, 0, situation: true) } }
                        ForEach(Self.continents, id: \.self) { c in
                            titre(c)
                            ForEach(deplier(enfants["/" + c] ?? [], 0, enfants), id: \.0.id) { r, n in ligne(r, n, enfants: enfants[r.id] != nil) }
                        }
                    } else if trouves.isEmpty {
                        Text("Aucun résultat").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(30)
                    } else {
                        ForEach(trouves) { ligne($0, 0, situation: true) }
                    }
                }
                .padding(8)
            }
        }
        .frame(width: 340, height: 480)
        .onAppear { saisie = true }
    }

    private func plat(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR")).replacingOccurrences(of: "-", with: " ") }

    private var trouves: [Region] {
        let q = plat(texte.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return [] }
        // Un nom qui commence par la recherche passe devant.
        return m.regions.filter { plat($0.nom).contains(q) || plat($0.id).contains(q) }
            .sorted { (plat($0.nom).hasPrefix(q) ? 0 : 1, $0.nom.count) < (plat($1.nom).hasPrefix(q) ? 0 : 1, $1.nom.count) }
    }

    /// Met à plat l'arbre, en ne gardant que ce qui est déplié.
    private func deplier(_ l: [Region], _ n: Int, _ enfants: [String: [Region]]) -> [(Region, Int)] {
        l.flatMap { r in [(r, n)] + (deplies.contains(r.id) ? deplier(enfants[r.id] ?? [], n + 1, enfants) : []) }
    }

    private func titre(_ t: String) -> some View {
        Text(t).font(.callout.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 3)
    }

    private func choisir(_ r: Region) { m.regionChoisie = r.id; ouvert = false }

    private func ligne(_ r: Region, _ niveau: Int, enfants: Bool = false, situation: Bool = false) -> some View {
        HStack(spacing: 4) {
            Button { choisir(r) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(r.nom)
                        if situation { Text(m.situation(r)).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if r.id == m.regionChoisie { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
                .padding(.leading, CGFloat(8 + niveau * 18)).padding(.vertical, 5).contentShape(.rect)
            }
            .buttonStyle(.plain)
            if enfants {
                Button { if !deplies.insert(r.id).inserted { deplies.remove(r.id) } } label: {
                    Image(systemName: deplies.contains(r.id) ? "chevron.down" : "chevron.right").frame(width: 28, height: 24).contentShape(.rect)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(deplies.contains(r.id) ? "Replier \(r.nom)" : "Voir les régions : \(r.nom)")
            }
        }
        .padding(.trailing, 4)
        .background(r.id == m.regionChoisie ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
    }
}
