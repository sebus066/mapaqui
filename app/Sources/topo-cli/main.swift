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
if a.count == 5, a[1] == "traces" { // topo-cli traces <outil> <dossier des volumes> <cache> : liste, puis supprime le premier parcours (faux appareil)
    let m = Montre(outil: URL(fileURLWithPath: a[2]), volumes: URL(fileURLWithPath: a[3])), c = URL(fileURLWithPath: a[4])
    func voir(_ l: [TraceMontre]) { for t in l { print(" ", t.id, "«\(t.nom)»", t.distance.map { Int($0) } as Any, t.supprimable ? "" : "sans copie") } }
    do {
        let l = try await m.traces(cache: c); voir(l)
        if let t = l.first(where: \.supprimable) {
            let garde = try Data(contentsOf: t.copie!)
            try Data(garde.reversed()).write(to: t.copie!)
            do { try await m.supprimerTrace(t); print("DANGER") } catch { print("contenu différent :", error.localizedDescription) }
            try garde.write(to: t.copie!)
            try await m.supprimerTrace(t); print("supprimé :", t.id)
            do { try await m.supprimerTrace(t); print("DANGER") } catch { print("2e fois :", error.localizedDescription) }
        }
        voir(try await m.traces(cache: c))
    } catch { print("ERREUR", error.localizedDescription) }
    exit(0)
}
if a.count >= 5, a[1] == "maj" { // topo-cli maj <adresse> <version actuelle> <cible.app> [relancer] : cherche puis installe une mise à jour
    guard let n = try await MiseAJour.chercher(actuelle: a[3], source: URL(string: a[2])!) else { print("à jour"); exit(0) }
    print("disponible :", n.version, n.octets)
    let cible = URL(fileURLWithPath: a[4])
    do { try await n.installer(cible: cible, identifiant: Bundle(url: cible)?.bundleIdentifier ?? "fr.local.mapaqui") { _ in } } catch { print("refusée :", error.localizedDescription); exit(1) }
    if a.count > 5 { try MiseAJour.relancer(cible) }
    print("installée"); exit(0)
}
if a.count >= 3, a[1] == "lire" { // topo-cli lire <gpx ou fit>…
    for f in a[2...] {
        do { let (t, n) = try Trace.lire(URL(fileURLWithPath: f)); print(f.split(separator: "/").last!, "«\(t.nom)»", t.points.count, "points", Int(t.distance), "m", t.points[0], "autres :", n) }
        catch { print(f.split(separator: "/").last!, "refusé :", error.localizedDescription) }
    }
    exit(0)
}
if a.count == 3, a[1] == "essais" { // topo-cli essais <dossier vide> : bibliothèque, fiches, pentes, rythme
    let d = URL(fileURLWithPath: a[2]); var ok = true
    func voir(_ c: Bool, _ n: String) { print(c ? "PASS" : "FAIL", n); ok = ok && c }
    // 1 km plat, puis 1 km à 10 %, puis 500 m à 25 %
    var p: [PointTrace] = []
    for i in 0...100 { p.append(PointTrace(lat: 42.8 + Double(i) * 0.00009, lon: 2.5, ele: 100)) }
    for i in 1...100 { p.append(PointTrace(lat: 42.809 + Double(i) * 0.00009, lon: 2.5, ele: 100 + Double(i))) }
    for i in 1...50 { p.append(PointTrace(lat: 42.818 + Double(i) * 0.00009, lon: 2.5, ele: 200 + Double(i) * 2.5)) }
    let t = Trace(nom: "Essai", points: p), pe = t.pentes!
    voir(Trace.classe(pente: pe[50]) == 0 && Trace.classe(pente: pe[150]) == 1 && Trace.classe(pente: pe[230]) == 4 && Trace.classe(pente: -12) == 2, "classes de pente \(Int(pe[50])) \(Int(pe[150])) \(Int(pe[230]))")
    let lent = t.temps(Allure(plat: 3, montee: 300)).last!, vite = t.temps(Allure(plat: 6, montee: 600)).last!
    voir(abs(lent - 2 * vite) < 1 && abs(vite - (2.5 / 6 * 3600 + 225.0 / 600 * 3600)) < 30, "durée selon le rythme \(Int(vite)) s")
    let b = Bibliotheque(dans: d)
    voir(b.liste().isEmpty, "bibliothèque vide au départ")
    var g = TraceGardee(nom: "Tour", activite: .vtt, etapes: [p[0], p[250]], troncons: [p])
    try! b.garder(g)
    voir(b.liste().map(\.id) == [g.id] && b.liste()[0].troncons == g.troncons && abs(g.distance - t.distance) < 1 && Int(g.montee!) == 225, "tracé rangé puis relu")
    g.nom = "Tour du pic"; try! b.garder(g); try! b.garder(TraceGardee(nom: "Autre", activite: .pied, date: Date(timeIntervalSinceNow: -86400), etapes: [p[0]], troncons: [[p[0], p[1]]]))
    voir(b.liste().map(\.nom) == ["Tour du pic", "Autre"], "même tracé mis à jour, le plus récent d'abord")
    try! b.oublier(g.id); voir(b.liste().map(\.nom) == ["Autre"], "tracé supprimé")
    try? "abîmé".write(to: b.dossier.appendingPathComponent("x.json"), atomically: true, encoding: .utf8)
    voir(b.liste().count == 1, "fichier abîmé ignoré")
    var o = Options(); o.equidistance = 20
    FicheCarte.garder(FicheCarte(nom: "Fenouillèdes", zone: Zone(ouest: 2.44, sud: 42.76, est: 2.56, nord: 42.85), region: nil, theme: "trail", options: o, date: Date(timeIntervalSinceNow: -200 * 86400)), pour: "TM_Fenouilledes.img", dans: d)
    FicheCarte.garder(FicheCarte(nom: "Andorre", zone: nil, region: "andorra", theme: "rando", options: Options()), pour: "TM_Andorre.img", dans: d)
    let f = FicheCarte.lire(d)
    voir(f.count == 2 && f["TM_Fenouilledes.img"]!.ancienne() && !f["TM_Andorre.img"]!.ancienne() && f["TM_Fenouilledes.img"]!.options.equidistance == 20 && f["TM_Andorre.img"]!.region == "andorra", "fiches de cartes et âge")
    exit(ok ? 0 : 1)
}
if a.count == 7, a[1] == "boucle" { // topo-cli boucle <pied|route|vtt> <km> <cap> <lat,lon> <sortie sans extension> : boucle automatique
    let act = a[2] == "route" ? Activite.route : a[2] == "vtt" ? .vtt : .pied, c = a[5].split(separator: ",").compactMap { Double($0) }, t0 = Date()
    guard c.count == 2, let km = Double(a[3]), let cap = Double(a[4]) else { print("arguments"); exit(2) }
    do {
        guard let b = try await Chemins(cache: ProcessInfo.processInfo.environment["TOPO_CACHE"].map { URL(fileURLWithPath: $0) }).boucle(depuis: PointTrace(lat: c[0], lon: c[1]), distance: km * 1000, cap: cap, act) else { print("AUCUNE"); exit(1) }
        let t = Trace(nom: "Boucle", points: TraceGardee.points(b.troncons))
        try t.gpx().write(to: URL(fileURLWithPath: a[6] + ".gpx"))
        print("OK", Int(t.distance), "m,", b.etapes.count, "étapes,", Int(Date().timeIntervalSince(t0)), "s")
    } catch { print("ERREUR", error.localizedDescription); exit(1) }
    exit(0)
}
if a.count >= 6, a[1] == "trace" { // topo-cli trace <pied|route|vtt> <sortie sans extension> <lat,lon> <lat,lon>… : tracé sur les chemins
    do {
        let act = a[2] == "route" ? Activite.route : a[2] == "vtt" ? .vtt : .pied, c = Chemins(), t0 = Date()
        let e = a[4...].map { $0.split(separator: ",").map { Double($0)! } }.map { PointTrace(lat: $0[0], lon: $0[1]) }
        var p: [PointTrace] = []
        for (u, v) in zip(e, e.dropFirst()) {
            guard let r = try await c.relier(u, v, act) else { print("aucun chemin"); exit(1) }
            print(String(format: "%.1f s  %d points", Date().timeIntervalSince(t0), r.count)); p += r
        }
        let t = Trace(nom: "Tour d'essai é&<", points: try await Chemins.altitudes(Chemins.affiner(p)))
        try t.gpx().write(to: URL(fileURLWithPath: a[3] + ".gpx")); try t.fit(act).write(to: URL(fileURLWithPath: a[3] + ".fit"))
        print("OK", Int(t.distance), "m", t.denivele as Any, Int(t.temps(act.allure).last!), "s")
        for x in [".gpx", ".fit"] { let l = try Trace.lire(URL(fileURLWithPath: a[3] + x)).trace; print(x, l.nom, l.points.count, Int(l.distance), l.denivele as Any) }
        exit(0)
    } catch { print("ERREUR \(error.localizedDescription)"); exit(1) }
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
var choix = Options(); elements(&choix)
do {
    let carte = try await Fabrique(ressources: URL(fileURLWithPath: a[1]), travail: URL(fileURLWithPath: a[2]))
        .creer(nom: a[3], zone: Zone(ouest: c[0], sud: c[1], est: c[2], nord: c[3]), theme: theme, options: choix) { e, p in
            print(String(format: "%5.1f s  %@ %3.0f %%", Date().timeIntervalSince(debut), e.titre, p * 100))
        }
    print("OK \(carte.fichier.path) \(carte.octets) octets")
} catch { print("ERREUR \(error.localizedDescription)"); exit(1) }
