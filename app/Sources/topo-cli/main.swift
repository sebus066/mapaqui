import Foundation
import TopoCore

// Outil d'essai : topo-cli <ressources> <sortie> <nom> <ouest,sud,est,nord> <thème>
//          topo-cli region <ressources> <travail> <région> <thème> <équidistance> <bâtiments 0/1>
let a = CommandLine.arguments
/// TOPO_ELEMENTS=sentiers,eau : éléments affichés ; « -eau » : tout sauf l'eau.
func elements(_ o: inout Options) {
    guard let v = ProcessInfo.processInfo.environment["TOPO_ELEMENTS"] else { return }
    if v.hasPrefix("-") { o.affiches = Options.tout.subtracting([Element(rawValue: String(v.dropFirst()))!]) }
    else { o.affiches = v == "tout" ? Options.tout : Set(v.split(separator: ",").map { Element(rawValue: String($0))! }) }
}
if a.count == 5, a[1] == "volume" { // topo-cli volume <outil> <dossier des volumes> <carte.img> : essai sur un faux appareil
    let m = Montre(outil: URL(fileURLWithPath: a[2]), volumes: URL(fileURLWithPath: a[3])), f = URL(fileURLWithPath: a[4])
    let o = try FileManager.default.attributesOfItem(atPath: a[4])[.size] as! Int64
    let c = CarteFaite(fichier: f, nom: "essai", nomMontre: f.lastPathComponent, octets: o)
    print(try await m.etat() as Any)
    try await m.envoyer(c) { _ in }
    do { try await m.envoyer(c) { _ in } } catch { print("2e envoi refusé : \(error.localizedDescription)") }
    for x in try await m.etat()!.cartes {
        do { try await m.recuperer(x, vers: URL(fileURLWithPath: a[3] + "/copie-" + x.fichier)) { _ in }; print("copiée :", x.fichier) } catch { print("copie refusée, \(x.fichier) : \(error.localizedDescription)") }
    }
    do { try await m.supprimer(CarteMontre(fichier: "MapEssai.img", octets: 1)) } catch { print("taille différente : \(error.localizedDescription)") }
    for n in ["gmapbmap.img", "GMAPPROM.IMG", "D1234567A.img", "../secret.img", "GarminDevice.xml"] {
        do { try await m.supprimer(CarteMontre(fichier: n, octets: 2)); print("DANGER", n) } catch { print("refusée, \(n) : \(error.localizedDescription)") }
    }
    print(try await m.etat()!.cartes.map(\.fichier)); for x in try await m.etat()!.cartes where x.modifiable { try await m.supprimer(x) }; print(try await m.etat()!.cartes.map(\.fichier))
    exit(0)
}
if a.count == 8, a[1] == "region" {
    guard let r = Region.toutes(URL(fileURLWithPath: a[2])).first(where: { $0.id == a[4] }), let t = Theme.tous.first(where: { $0.id == a[5] }) else { print("inconnu"); exit(2) }
    var o = Options(); o.equidistance = Int(a[6]) ?? 20; o[.batiments] = a[7] == "1"
    elements(&o)
    let t0 = Date()
    final class Suivi: @unchecked Sendable { var e = -1, d = -1 }
    let v = Suivi()
    do {
        let c = try await GrandeCarte(ressources: URL(fileURLWithPath: a[2]), travail: URL(fileURLWithPath: a[3])).creer(nom: r.nom, region: r, theme: t, options: o) { e, p in
            let k = Int(p * 20)
            if e.rawValue != v.e || k != v.d { v.e = e.rawValue; v.d = k; print(String(format: "%7.1f s  %@ %3.0f %%", Date().timeIntervalSince(t0), e.titre, p * 100)); fflush(stdout) }
        }
        print("OK \(c.fichier.path) \(c.octets) octets en \(Int(Date().timeIntervalSince(t0))) s"); exit(0)
    } catch { print("ERREUR \(error.localizedDescription)"); exit(1) }
}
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
