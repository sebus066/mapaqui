import SwiftUI
import TopoCore

/// Cases à cocher, groupées et repliables, avec des sélections toutes faites.
struct ChoixElements: View {
    @EnvironmentObject var m: Modele
    @State private var ouverts: Set<Element.Groupe> = [.chemins, .remarquables]

    private let modeles: [(String, Set<Element>)] = [("Essentiel", Options.essentiel), ("Rando", Options.randonnee), ("Vélo", Options.cyclisme), ("Tout", Options.tout)]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                ForEach(modeles, id: \.0) { nom, choix in
                    let actif = m.options.affiches == choix
                    Button { m.options.affiches = choix } label: {
                        Text(nom).fontWeight(actif ? .semibold : .regular).frame(maxWidth: .infinity).padding(.vertical, 5)
                            .foregroundStyle(actif ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .background(actif ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .rect(cornerRadius: 6))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(actif ? .isSelected : [])
                }
            }
            .padding(.bottom, 6)
            ForEach(Element.Groupe.allCases) { g in
                let n = g.elements.filter { m.options[$0] }.count
                Button { withAnimation(.easeOut(duration: 0.15)) { if !ouverts.insert(g).inserted { ouverts.remove(g) } } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(ouverts.contains(g) ? 90 : 0)).foregroundStyle(.secondary).frame(width: 14)
                        Text(g.rawValue).fontWeight(.medium)
                        Spacer()
                        Text("\(n) sur \(g.elements.count)").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint(ouverts.contains(g) ? "Replier" : "Déplier")
                if ouverts.contains(g) {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(g.elements) { e in
                            Toggle(e.titre, isOn: $m.options[e]).toggleStyle(.checkbox)
                        }
                    }
                    .padding(.leading, 20).padding(.bottom, 8)
                }
            }
            if !m.options[.sentiers] || !m.options[.cyclables] {
                Text("Ce qui est masqué n'est plus utilisé pour calculer un itinéraire sur l'appareil.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
