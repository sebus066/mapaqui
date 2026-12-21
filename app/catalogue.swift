// Construit Donnees/regions.json à partir du catalogue mondial de Geofabrik.
//   curl -o index.json https://download.geofabrik.de/index-v1.json
//   swift catalogue.swift index.json Donnees/regions.json
// Les numéros déjà attribués sont conservés : ils identifient les cartes sur la montre.
import Foundation

struct Sortie: Codable {
    var id, nom, chemin: String
    var num: Int?
    var parent: String?      // région qui contient celle-ci
    var continent: String?
    var latin: Bool?         // false : noms à prendre en anglais à défaut du français
    var contours: [[[Double]]]
}

let a = CommandLine.arguments
let index = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: a[1]))) as! [String: Any]
let anciens = (try? JSONDecoder().decode([Sortie].self, from: Data(contentsOf: URL(fileURLWithPath: a[2])))) ?? []
/// Geofabrik écrit tantôt « europe/france », tantôt « europe/france/france ».
func cle(_ c: String) -> String {
    let m = c.split(separator: "/")
    return (m.count > 1 && m[m.count - 1] == m[m.count - 2] ? m.dropLast() : m[...]).joined(separator: "/")
}
let parChemin = Dictionary(uniqueKeysWithValues: anciens.enumerated().map { (cle($1.chemin), ($1.num ?? $0, $1)) })
var suivant = (parChemin.values.map(\.0).max() ?? -1) + 1

let continents = ["africa": "Afrique", "antarctica": "Antarctique", "asia": "Asie", "australia-oceania": "Océanie", "central-america": "Amérique centrale",
                  "europe": "Europe", "north-america": "Amérique du Nord", "south-america": "Amérique du Sud"]
let francais = [
    "alps": "Alpes (tout le massif)", "american-oceania": "Océanie américaine", "azores": "Açores", "britain-and-ireland": "Royaume-Uni et Irlande",
    "canary-islands": "Îles Canaries", "comores": "Comores", "dach": "Allemagne, Autriche et Suisse", "great-britain": "Grande-Bretagne",
    "guernsey-jersey": "Guernesey et Jersey", "isle-of-man": "Île de Man", "kosovo": "Kosovo", "ile-de-clipperton": "Île Clipperton", "sea": "Asie du Sud-Est",
    "south-africa-and-lesotho": "Afrique du Sud et Lesotho", "gcc-states": "Pays du Golfe", "haiti-and-domrep": "Haïti et République dominicaine",
    "israel-and-palestine": "Israël et Palestine", "malaysia-singapore-brunei": "Malaisie, Singapour et Brunei", "senegal-and-gambia": "Sénégal et Gambie",
    "guyane": "Guyane", "reunion": "La Réunion", "antarctica": "Antarctique", "us": "États-Unis", "england": "Angleterre", "scotland": "Écosse", "wales": "Pays de Galles",
    "bayern": "Bavière", "sachsen": "Saxe", "hessen": "Hesse", "niedersachsen": "Basse-Saxe", "rheinland-pfalz": "Rhénanie-Palatinat", "saarland": "Sarre",
    "nordrhein-westfalen": "Rhénanie-du-Nord-Westphalie", "baden-wuerttemberg": "Bade-Wurtemberg", "thueringen": "Thuringe", "brandenburg": "Brandebourg (avec Berlin)",
    "catalunya": "Catalogne", "cataluna": "Catalogne", "andalucia": "Andalousie", "aragon": "Aragon", "castilla-y-leon": "Castille-et-León", "castilla-la-mancha": "Castille-La Manche",
    "pais-vasco": "Pays basque", "galicia": "Galice", "asturias": "Asturies", "islas-baleares": "Îles Baléares", "cantabria": "Cantabrie", "navarra": "Navarre", "valencia": "Pays valencien",
    "corse": "Corse", "sud": "Italie du Sud", "isole": "Sicile et Sardaigne", "centro": "Italie centrale", "nord-est": "Italie du Nord-Est", "nord-ovest": "Italie du Nord-Ouest",
    "quebec": "Québec", "british-columbia": "Colombie-Britannique", "us/california": "Californie", "us/florida": "Floride", "us/louisiana": "Louisiane", "us/hawaii": "Hawaï",
]
let nonLatins: Set<String> = ["JP", "CN", "KR", "KP", "TW", "HK", "MO", "RU", "UA", "BY", "BG", "MK", "RS", "GR", "CY", "GE", "AM", "IL", "PS", "JO", "LB", "SY", "IQ", "IR", "SA", "AE", "QA",
    "BH", "KW", "OM", "YE", "EG", "LY", "TN", "DZ", "MA", "EH", "SD", "TD", "ER", "ET", "DJ", "MR", "IN", "NP", "BT", "BD", "LK", "MM", "TH", "LA", "KH", "MN", "KZ", "KG", "TJ", "AF", "PK", "MV"]
let ailleurs: Set<String> = ["crimean-fed-district", "gcc-states", "israel-and-palestine", "sea"]
let langue = Locale(identifier: "fr_FR")

/// Douglas-Peucker sur un anneau fermé.
func simplifier(_ p: [[Double]], _ tol: Double) -> [[Double]] {
    guard p.count > 6 else { return p }
    var garde = [Bool](repeating: false, count: p.count)
    let milieu = p.indices.max { hypot(p[$0][0] - p[0][0], p[$0][1] - p[0][1]) < hypot(p[$1][0] - p[0][0], p[$1][1] - p[0][1]) }!
    garde[0] = true; garde[p.count - 1] = true; garde[milieu] = true
    var pile = [(0, milieu), (milieu, p.count - 1)]
    while let (d, f) = pile.popLast() {
        if f - d < 2 { continue }
        let dx = p[f][0] - p[d][0], dy = p[f][1] - p[d][1], n = hypot(dx, dy)
        var pire = 0.0, ou = d
        for i in (d + 1)..<f {
            let ex = p[i][0] - p[d][0], ey = p[i][1] - p[d][1]
            let e = n < 1e-12 ? hypot(ex, ey) : abs(ex * dy - ey * dx) / n
            if e > pire { pire = e; ou = i }
        }
        if pire > tol { garde[ou] = true; pile += [(d, ou), (ou, f)] }
    }
    return p.indices.filter { garde[$0] }.map { p[$0] }
}
func surface(_ p: [[Double]]) -> Double { abs(zip(p, p.dropFirst()).reduce(0) { $0 + $1.0[0] * $1.1[1] - $1.1[0] * $1.0[1] }) / 2 }

let traits = index["features"] as! [[String: Any]]
var props: [String: [String: Any]] = [:]
for t in traits { let p = t["properties"] as! [String: Any]; props[p["id"] as! String] = p }
func iso(_ id: String) -> Set<String> {
    let p = props[id]!, c = Set(p["iso3166-1:alpha2"] as? [String] ?? [])
    if !c.isEmpty { return c }
    return (p["parent"] as? String).map { props[$0] == nil ? [] : iso($0) } ?? []
}
func racine(_ id: String) -> String { id == "russia" ? "europe" : (props[id]!["parent"] as? String).map(racine) ?? id }
func propre(_ id: String) -> String { // identifiant sans « / », car il nomme aussi un dossier
    return parChemin[cle(chemin(id))]?.1.id ?? id.replacingOccurrences(of: "/", with: "-")
}
func chemin(_ id: String) -> String {
    let u = (props[id]!["urls"] as! [String: String])["pbf"]!
    return String(u.dropFirst("https://download.geofabrik.de/".count).dropLast("-latest.osm.pbf".count))
}

var liste: [Sortie] = []
for t in traits {
    let p = t["properties"] as! [String: Any], id = p["id"] as! String
    if continents[id] != nil, id != "antarctica" { continue }
    let ch = chemin(id), ancien = parChemin[cle(ch)], pays = p["iso3166-1:alpha2"] as? [String] ?? []
    let nom = ancien?.1.nom ?? francais[id] ?? (pays.count == 1 ? langue.localizedString(forRegionCode: pays[0]) : nil)
        ?? (p["name"] as! String).replacingOccurrences(of: "Federal District", with: "(district fédéral)")
    let g = t["geometry"] as! [String: Any]
    let polys = (g["type"] as! String) == "Polygon" ? [g["coordinates"] as! [[[Double]]]] : g["coordinates"] as! [[[[Double]]]]
    var anneaux = polys.map { $0[0] }.sorted { surface($0) > surface($1) }
    let total = anneaux.map(surface).reduce(0, +)
    anneaux = Array(anneaux.enumerated().filter { $0 < 1 || surface($1) > total * 0.002 }.map(\.1).prefix(40))
    let tol = max(0.004, total.squareRoot() / 350)
    let contours = ancien?.1.contours ?? anneaux.map { simplifier($0, tol).map { [($0[0] * 1000).rounded() / 1000, (max(-85, min(85, $0[1])) * 1000).rounded() / 1000] } }
    let parent = p["parent"] as? String
    liste.append(Sortie(id: propre(id), nom: nom, chemin: ch, num: ancien?.0, parent: parent.flatMap { continents[$0] == nil ? propre($0) : nil },
                        continent: continents[racine(id)]!, latin: ailleurs.contains(id) || !iso(id).isDisjoint(with: nonLatins) ? false : nil, contours: contours))
}
for i in liste.indices.sorted(by: { liste[$0].chemin < liste[$1].chemin }) where liste[i].num == nil { liste[i].num = suivant; suivant += 1 }
liste.sort { $0.nom.compare($1.nom, options: [.caseInsensitive, .diacriticInsensitive], locale: langue) == .orderedAscending }
precondition(Set(liste.map(\.id)).count == liste.count && Set(liste.map(\.num)).count == liste.count, "doublon")
let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
try e.encode(liste).write(to: URL(fileURLWithPath: a[2]))
print(liste.count, "régions")
