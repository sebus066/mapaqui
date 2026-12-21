import Foundation
import TopoCore

// Outil d'essai : topo-cli <ressources> <sortie> <nom> <ouest,sud,est,nord> <thème>
let a = CommandLine.arguments
guard a.count == 6 else { print("topo-cli <ressources> <sortie> <nom> <ouest,sud,est,nord> <theme>"); exit(2) }
let c = a[4].split(separator: ",").compactMap { Double($0) }
guard c.count == 4, let theme = Theme.tous.first(where: { $0.id == a[5] }) else { print("zone ou thème invalide"); exit(2) }
let debut = Date()
do {
    let carte = try await Fabrique(ressources: URL(fileURLWithPath: a[1]), travail: URL(fileURLWithPath: a[2]))
        .creer(nom: a[3], zone: Zone(ouest: c[0], sud: c[1], est: c[2], nord: c[3]), theme: theme, options: Options()) { e, p in
            print(String(format: "%5.1f s  %@ %3.0f %%", Date().timeIntervalSince(debut), e.titre, p * 100))
        }
    print("OK \(carte.fichier.path) \(carte.octets) octets")
} catch { print("ERREUR \(error.localizedDescription)"); exit(1) }
