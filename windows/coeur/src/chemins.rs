//! Calcule un itinéraire sur les chemins d'OpenStreetMap, sur le PC. Mêmes règles que `Chemins.swift`.
use crate::{osm, relief, trace::{Activite, Point}, zone::Zone, Res, Souci, Suivi};
use rustc_hash::{FxHashMap, FxHashSet};
use std::collections::BinaryHeap;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex};

/// Coût par mètre, 1 pour un chemin idéal, plus pour ce qu'on préfère éviter, 0 si c'est interdit.
#[derive(Debug, Clone, Copy, PartialEq, Default, Serialize, Deserialize)]
pub struct Couts { pub pied: f64, pub route: f64, pub vtt: f64, pub sens: i8 }
#[derive(Serialize, Deserialize)]
struct Voie { id: i64, noeuds: Vec<i64>, c: Couts }
#[derive(Default, Serialize, Deserialize)]
struct Secteur { voies: Vec<Voie>, lieux: FxHashMap<i64, Point> }

const PAS: f64 = 0.04;

#[derive(Default)]
pub struct Chemins {
    secteurs: Mutex<FxHashMap<(i64, i64), Arc<Secteur>>>,
    /// Secteurs déjà lus, gardés un mois sur le disque : redessiner au même endroit ne redemande rien à OpenStreetMap.
    cache: Option<PathBuf>,
}

/// Morceaux de carte à télécharger pour relier deux points.
fn cases(a: Point, b: Point) -> Vec<(i64, i64)> {
    let m = (0.25 * (a.lat - b.lat).abs().max((a.lon - b.lon).abs())).max(0.006);
    let k = |v: f64| (v / PAS).floor() as i64;
    let ((x0, x1), (y0, y1)) = ((k(a.lon.min(b.lon) - m), k(a.lon.max(b.lon) + m)), (k(a.lat.min(b.lat) - m), k(a.lat.max(b.lat) + m)));
    (y0..=y1).flat_map(|y| (x0..=x1).map(move |x| (x, y))).collect()
}
const MAXIMUM: usize = 20;

/// Point situé à `metres` de `p`, dans la direction `cap` (degrés, 0 pour le nord).
fn vers(p: Point, cap: f64, metres: f64) -> Point {
    let r = cap.to_radians();
    Point::new(p.lat + metres * r.cos() / 111_195.0, p.lon + metres * r.sin() / (111_320.0 * p.lat.to_radians().cos()))
}
/// Les tronçons mis bout à bout, sans répéter les points de jonction.
pub fn assembler(troncons: &[Vec<Point>]) -> Vec<Point> {
    let mut p: Vec<Point> = Vec::new();
    for t in troncons { let saute = usize::from(p.last() == t.first()); p.extend_from_slice(&t[saute.min(t.len())..]) }
    p
}
fn longueur(p: &[Point]) -> f64 { p.windows(2).map(|w| w[0].distance(&w[1])).sum() }

impl Chemins {
    pub fn avec_cache(dossier: &Path) -> Chemins { Chemins { cache: Some(dossier.join("chemins-1")), ..Default::default() } }
    fn fichier(&self, (x, y): (i64, i64)) -> Option<PathBuf> { self.cache.as_ref().map(|d| d.join(format!("{x}_{y}.json"))) }
    fn relire(&self, c: (i64, i64)) -> Option<Secteur> {
        let f = self.fichier(c)?;
        let age = std::fs::metadata(&f).ok()?.modified().ok()?.elapsed().ok()?;
        if age.as_secs() > 30 * 86_400 { return None }
        serde_json::from_slice(&std::fs::read(f).ok()?).ok()
    }
    fn ranger(&self, s: &Secteur, c: (i64, i64)) {
        let Some(f) = self.fichier(c) else { return };
        if let (Some(d), Ok(j)) = (f.parent(), serde_json::to_vec(s)) { let _ = std::fs::create_dir_all(d); relief::ecrire_entier(&f, &j) }
    }

    /// `None` si aucun chemin ne relie les deux points. `eviter` : tracé déjà parcouru, repris seulement faute de mieux.
    pub fn relier(&self, a: Point, b: Point, act: Activite, eviter: &[Point], annule: &AtomicBool) -> Res<Option<Vec<Point>>> { self.relier_a(a, b, act, eviter, 300.0, annule) }

    /// `accroche` : distance maximale entre un point et le chemin où il se pose, en mètres.
    fn relier_a(&self, a: Point, b: Point, act: Activite, eviter: &[Point], accroche: f64, annule: &AtomicBool) -> Res<Option<Vec<Point>>> {
        let cases = cases(a, b);
        if cases.len() > MAXIMUM { return Err(Souci::new("Ces deux points sont trop éloignés pour suivre les chemins d'un coup. Ajoute un point intermédiaire, ou passe en ligne droite.")) }
        let manquantes: Vec<_> = {
            let mut s = self.secteurs.lock().unwrap();
            for c in &cases { if !s.contains_key(c) { if let Some(x) = self.relire(*c) { s.insert(*c, Arc::new(x)); } } }
            cases.iter().copied().filter(|c| !s.contains_key(c)).collect()
        };
        // Deux demandes à la fois au plus, par respect pour le serveur d'OpenStreetMap.
        relief::en_parallele(&manquantes, 2, |&(x, y)| {
            let z = Zone::new(x as f64 * PAS, y as f64 * PAS, (x + 1) as f64 * PAS, (y + 1) as f64 * PAS);
            let s = analyser(&osm::telecharger(&z, &Suivi { annule, av: &|_, _| {} })?);
            self.ranger(&s, (x, y));
            self.secteurs.lock().unwrap().insert((x, y), Arc::new(s));
            Ok(())
        })?;
        let l: Vec<_> = {
            let mut s = self.secteurs.lock().unwrap();
            if s.len() > 150 { s.retain(|c, _| cases.contains(c)) }
            cases.iter().filter_map(|c| s.get(c).cloned()).collect()
        };
        Ok(chercher(a, b, act, &l, eviter, accroche))
    }

    /// Comme `relier`, en passant par le milieu quand les deux points sont trop loin pour un seul calcul.
    /// Un point loin de tout chemin se pose sur le plus proche, jusqu'à 1,5 km.
    fn relier_loin(&self, a: Point, b: Point, act: Activite, eviter: &[Point], annule: &AtomicBool) -> Res<Option<Vec<Point>>> {
        if cases(a, b).len() <= MAXIMUM {
            if let Some(r) = self.relier(a, b, act, eviter, annule)? { return Ok(Some(r)) }
            return self.relier_a(a, b, act, eviter, 1500.0, annule)
        }
        let m = Point::new((a.lat + b.lat) / 2.0, (a.lon + b.lon) / 2.0);
        let Some(u) = self.relier_loin(a, m, act, eviter, annule)? else { return Ok(None) };
        let e: Vec<Point> = eviter.iter().chain(&u).copied().collect();
        let Some(v) = self.relier_loin(*u.last().unwrap(), b, act, &e, annule)? else { return Ok(None) };
        Ok(Some(u.into_iter().chain(v.into_iter().skip(1)).collect()))
    }

    /// Boucle d'environ `distance` mètres qui part de `s` vers `cap` (degrés, 0 pour le nord) et y revient.
    /// Les étapes sont posées sur un cercle qui passe par le départ, puis reliées par les chemins ; le cercle est ajusté si la longueur ne va pas.
    pub fn boucle(&self, s: Point, d: f64, cap: f64, act: Activite, annule: &AtomicBool) -> Res<Option<(Vec<Point>, Vec<Vec<Point>>)>> {
        let (mut rayon, mut decale) = (d / 1.3 / (2.0 * std::f64::consts::PI), 0.0);
        let mut essais: Vec<(f64, f64)> = Vec::new();
        let mut meilleure: Option<(Vec<Point>, Vec<Vec<Point>>, f64)> = None;
        for _ in 0..6 {
            let Some((e, t)) = self.cercle(s, rayon, cap + decale, act, annule)? else { break };
            let l = longueur(&assembler(&t));
            if meilleure.as_ref().is_none_or(|m| (l - d).abs() < (m.2 - d).abs()) { meilleure = Some((e, t, l)) }
            if (l - d).abs() < d * 0.1 || l < 1.0 { break }
            // La longueur ne suit pas le rayon de façon régulière : on vise entre les deux meilleurs essais.
            essais.push((rayon, l));
            essais.sort_by(|x, y| (x.1 - d).abs().total_cmp(&(y.1 - d).abs()));
            rayon = match essais[..] {
                [u, v, ..] if u.1 != v.1 && (u.1 - d) * (v.1 - d) < 0.0 => u.0 + (d - u.1) * (v.0 - u.0) / (v.1 - u.1),
                _ => essais[0].0 * d / essais[0].1,
            };
            // Déjà essayé : les mêmes chemins reviendraient, on tourne un peu le cercle.
            if essais.iter().any(|x| (x.0 - rayon).abs() < rayon * 0.02) { decale = if decale <= 0.0 { 12.0 - decale } else { -decale } }
        }
        Ok(meilleure.map(|m| (m.0, m.1)))
    }

    fn cercle(&self, s: Point, rayon: f64, cap: f64, act: Activite, annule: &AtomicBool) -> Res<Option<(Vec<Point>, Vec<Vec<Point>>)>> {
        let n = ((2.0 * std::f64::consts::PI * rayon / 2500.0).ceil() as usize).max(4);
        let centre = vers(s, cap, rayon);
        let sommets: Vec<Point> = (1..n).map(|k| vers(centre, cap + 180.0 + k as f64 * 360.0 / n as f64, rayon)).collect();
        let (mut etapes, mut troncons, mut deja) = (vec![s], Vec::<Vec<Point>>::new(), Vec::<Point>::new());
        for (k, p) in sommets.iter().copied().chain([s]).enumerate() {
            if annule.load(std::sync::atomic::Ordering::Relaxed) { return Err(Souci::Annule) }
            let retour = k == sommets.len() && !troncons.is_empty();
            let but = if retour { etapes[0] } else { p };
            let Some(t) = self.relier_loin(*etapes.last().unwrap(), but, act, &deja, annule)? else {
                if retour { return Ok(None) }
                continue; // sommet dans un lac ou un terrain privé : on passe au suivant
            };
            deja.extend_from_slice(&t);
            etapes.push(*t.last().unwrap());
            if troncons.is_empty() { etapes[0] = t[0] }
            troncons.push(t);
        }
        if troncons.len() < 2 { return Ok(None) }
        // Un sommet au bout d'une impasse ferait faire un aller-retour : on coupe avant.
        for i in 0..troncons.len() - 1 {
            while troncons[i].len() > 2 && troncons[i + 1].len() > 2 && troncons[i][troncons[i].len() - 2] == troncons[i + 1][1] { troncons[i].pop(); troncons[i + 1].remove(0); }
            etapes[i + 1] = *troncons[i].last().unwrap();
        }
        Ok(Some((etapes, troncons)))
    }
}

/// Texte d'un attribut. Les clés et valeurs qui nous servent n'ont ni accent ni caractère spécial.
fn attribut<'a>(l: &'a str, n: &str) -> Option<&'a str> {
    let d = l.match_indices(n).find(|(i, _)| l[..*i].ends_with(' ') && l[i + n.len()..].starts_with("=\""))?.0 + n.len() + 2;
    l[d..].split('"').next()
}

fn analyser(morceaux: &[Vec<u8>]) -> Secteur {
    let (mut s, mut tous) = (Secteur::default(), FxHashMap::default());
    for m in morceaux {
        let (mut id, mut refs, mut tags) = (None, Vec::new(), FxHashMap::<String, String>::default());
        for brut in m.split(|o| *o == 10) {
            // Les bâtiments et le reste ne nous intéressent pas : on trie d'abord sur les octets.
            let brut = brut.trim_ascii_start();
            if brut.len() < 4 || brut[0] != b'<' { continue }
            let l = || std::str::from_utf8(brut).unwrap_or("");
            let entier = |n: &str| attribut(l(), n).and_then(|v| v.parse::<i64>().ok());
            match (brut[1], brut[2]) {
                (b'n', b'o') => {
                    let f = |n: &str| attribut(l(), n).and_then(|v| v.parse::<f64>().ok());
                    if let (Some(n), Some(la), Some(lo)) = (entier("id"), f("lat"), f("lon")) { tous.insert(n, Point::new(la, lo)); }
                }
                (b'w', _) => { id = entier("id"); refs = Vec::new(); tags.clear() }
                (b'n', b'd') if id.is_some() => refs.extend(entier("ref")),
                (b't', _) if id.is_some() => if let (Some(k), Some(v)) = (attribut(l(), "k"), attribut(l(), "v")) { tags.insert(k.into(), v.into()); },
                (b'/', b'w') => if let Some(id) = id.take() {
                    let c = couts(&|k| tags.get(k).map(String::as_str));
                    if (c.pied > 0.0 || c.route > 0.0 || c.vtt > 0.0) && refs.len() > 1 { s.voies.push(Voie { id, noeuds: std::mem::take(&mut refs), c }) }
                },
                _ => {}
            }
        }
    }
    for n in s.voies.iter().flat_map(|v| &v.noeuds) { if let Some(p) = tous.get(n) { s.lieux.insert(*n, *p); } }
    s
}

/// Vélo de route : bitume et voies cyclables. VTT : pistes et sentiers d'abord, routes pour les relier.
pub fn couts<'a>(t: &dyn Fn(&str) -> Option<&'a str>) -> Couts {
    let Some(h) = t("highway").filter(|_| t("area") != Some("yes") && t("motorroad") != Some("yes")) else { return Couts::default() };
    let (pied, route, vtt) = match h {
        "path" => (1.0, 1.3, 1.0),
        "track" => (1.0, 1.2, 1.0),
        "bridleway" => (1.0, 0.0, 1.1),
        "footway" => (1.0, 0.0, 1.8),
        "pedestrian" => (1.05, 2.0, 1.8),
        "steps" => (1.1, 0.0, 0.0),
        "cycleway" => (1.15, 1.0, 1.2),
        "living_street" | "residential" | "road" => (1.15, 1.1, 1.35),
        "service" => (1.15, 1.3, 1.35),
        "unclassified" => (1.25, 1.0, 1.4),
        "tertiary" | "tertiary_link" => (1.5, 1.0, 1.7),
        "secondary" | "secondary_link" => (2.2, 1.15, 2.5),
        "primary" | "primary_link" => (3.5, 1.8, 4.0),
        "trunk" | "trunk_link" => (6.0, 5.0, 8.0),
        _ => return Couts::default(), // autoroutes, chantiers, projets, via ferrata…
    };
    let mut c = Couts { pied, route, vtt, sens: 0 };
    let non = |a: &str| ["no", "private", "use_sidepath"].contains(&a);
    if t("access").is_some_and(non) { (c.pied, c.route, c.vtt) = (0.0, 0.0, 0.0) }
    let droit = |cle: &str, v: &mut f64, defaut: f64| if let Some(a) = t(cle) {
        if non(a) { *v = 0.0 } else if *v == 0.0 && ["yes", "designated", "permissive", "destination"].contains(&a) { *v = defaut }
    };
    droit("foot", &mut c.pied, 1.2);
    if h != "steps" { droit("bicycle", &mut c.route, 1.6); droit("bicycle", &mut c.vtt, 1.3) }

    // Revêtement : décisif pour un vélo de route. Sans indication, un chemin ou une piste est supposé non goudronné.
    let (sol, chemin, cyclable) = (t("surface").unwrap_or(""), ["path", "track", "bridleway"].contains(&h), h == "cycleway" || t("bicycle") == Some("designated"));
    let bitume = ["asphalt", "paved", "chipseal", "concrete", "paving_stones", "metal", "wood"].contains(&sol) || sol.starts_with("concrete:") || (sol.is_empty() && (t("tracktype") == Some("grade1") || !chemin));
    if !bitume {
        if ["compacted", "fine_gravel", "sett", "cobblestone", "unhewn_cobblestone"].contains(&sol) { c.route *= if cyclable { 1.5 } else { 2.5 } } // voies vertes stabilisées, pavés
        else if sol.is_empty() && cyclable { c.route *= 2.0 }
        else { c.route = 0.0 }
    }
    // Passages alpins difficiles : seulement s'il n'y a pas d'autre solution.
    if let Some(s) = t("sac_scale") {
        c.route = 0.0;
        if s == "alpine_hiking" { c.pied *= 2.0; c.vtt *= 6.0 } else if s.ends_with("_alpine_hiking") { c.pied *= 4.0; c.vtt = 0.0 }
        else if s == "demanding_mountain_hiking" { c.vtt *= 4.0 } else if s == "mountain_hiking" { c.vtt *= 1.3 }
    }
    if let Some(m) = t("mtb:scale").and_then(|m| m.chars().next()?.to_digit(10)).filter(|m| *m >= 3) { c.vtt *= if m == 3 { 1.5 } else { 4.0 } }
    c.sens = match t("oneway") { Some("1" | "true" | "yes") => 1, Some("-1") => -1, _ if t("junction") == Some("roundabout") => 1, _ => 0 };
    if t("oneway:bicycle") == Some("no") || t("cycleway").is_some_and(|x| x.starts_with("opposite")) { c.sens = 0 }
    c
}

#[derive(PartialEq)]
struct Tas(f64, usize);
impl Eq for Tas {}
impl PartialOrd for Tas { fn partial_cmp(&self, o: &Self) -> Option<std::cmp::Ordering> { Some(self.cmp(o)) } }
impl Ord for Tas { fn cmp(&self, o: &Self) -> std::cmp::Ordering { o.0.total_cmp(&self.0) } } // le plus petit d'abord

/// A* sur le graphe des chemins, d'un point posé sur le chemin le plus proche à un autre.
fn chercher(a: Point, b: Point, act: Activite, secteurs: &[Arc<Secteur>], eviter: &[Point], accroche: f64) -> Option<Vec<Point>> {
    let cle = |p: &Point| ((p.lat * 1e6).round() as i64, (p.lon * 1e6).round() as i64);
    let deja: FxHashSet<_> = eviter.iter().map(cle).collect();
    let (mut numero, mut vues) = (FxHashMap::<i64, usize>::default(), FxHashSet::default());
    let (mut lieux, mut suite): (Vec<Point>, Vec<Vec<(usize, f64)>>) = Default::default();
    let mut segments: Vec<(usize, usize, f64, i8)> = Vec::new();
    for s in secteurs {
        for v in &s.voies {
            if !vues.insert(v.id) { continue }
            let (c, sens) = match act { Activite::Pied => (v.c.pied, 0), Activite::Route => (v.c.route, v.c.sens), Activite::Vtt => (v.c.vtt, v.c.sens) };
            if c <= 0.0 { continue }
            let mut avant = None::<usize>;
            for id in &v.noeuds {
                let i = numero.get(id).copied().or_else(|| s.lieux.get(id).map(|p| { numero.insert(*id, lieux.len()); lieux.push(*p); suite.push(Vec::new()); lieux.len() - 1 }));
                if let (Some(i), Some(j)) = (i, avant) { if i != j {
                    let repasse = !deja.is_empty() && deja.contains(&cle(&lieux[i])) && deja.contains(&cle(&lieux[j]));
                    let d = lieux[i].distance(&lieux[j]) * c * if repasse { 4.0 } else { 1.0 };
                    if sens >= 0 { suite[j].push((i, d)) }
                    if sens <= 0 { suite[i].push((j, d)) }
                    segments.push((j, i, c, sens));
                } }
                avant = i;
            }
        }
    }

    // Groupes de chemins reliés entre eux : évite de s'accrocher à un bout de sentier isolé.
    let mut pere: Vec<usize> = (0..lieux.len()).collect();
    fn racine(p: &mut [usize], mut i: usize) -> usize { while p[i] != i { p[i] = p[p[i]]; i = p[i] } i }
    for s in &segments { let (x, y) = (racine(&mut pere, s.0), racine(&mut pere, s.1)); pere[x] = y }

    let mut accroches = |q: Point| { // la meilleure par groupe, à `accroche` mètres au plus (300 m d'habitude)
        let mut r: FxHashMap<usize, (Point, usize, f64)> = FxHashMap::default();
        let (kx, ky) = (111_320.0 * q.lat.to_radians().cos(), 111_195.0);
        for (i, s) in segments.iter().enumerate() {
            let (u, v) = (lieux[s.0], lieux[s.1]);
            let (ux, uy, dx, dy) = ((u.lon - q.lon) * kx, (u.lat - q.lat) * ky, (v.lon - u.lon) * kx, (v.lat - u.lat) * ky);
            let l = dx * dx + dy * dy;
            let t = if l == 0.0 { 0.0 } else { (-(ux * dx + uy * dy) / l).clamp(0.0, 1.0) };
            let d = (ux + t * dx).hypot(uy + t * dy);
            if d >= accroche { continue }
            let g = racine(&mut pere, s.0);
            if r.get(&g).is_none_or(|x| d < x.2) { r.insert(g, (Point::new(u.lat + t * (v.lat - u.lat), u.lon + t * (v.lon - u.lon)), i, d)); }
        }
        r
    };
    let (da, db) = (accroches(a), accroches(b));
    let g = da.keys().filter(|g| db.contains_key(g)).min_by(|i, j| (da[i].2 + db[i].2).total_cmp(&(da[j].2 + db[j].2)))?;
    let ((xp, xs, _), (yp, ys, _)) = (da[g], db[g]);

    // Deux sommets de plus : le départ et l'arrivée, posés au milieu de leur segment.
    let (dep, arr) = (lieux.len(), lieux.len() + 1);
    lieux.extend([xp, yp]);
    suite.extend([Vec::new(), Vec::new()]);
    let (sx, sy) = (segments[xs], segments[ys]);
    if sx.3 >= 0 { suite[dep].push((sx.1, xp.distance(&lieux[sx.1]) * sx.2)) }
    if sx.3 <= 0 { suite[dep].push((sx.0, xp.distance(&lieux[sx.0]) * sx.2)) }
    if sy.3 >= 0 { suite[sy.0].push((arr, yp.distance(&lieux[sy.0]) * sy.2)) }
    if sy.3 <= 0 { suite[sy.1].push((arr, yp.distance(&lieux[sy.1]) * sy.2)) }
    if xs == ys {
        let avance = lieux[sx.0].distance(&xp) <= lieux[sx.0].distance(&yp);
        if sx.3 == 0 || (sx.3 > 0) == avance { suite[dep].push((arr, xp.distance(&yp) * sx.2)) }
    }

    let (mut cout, mut venu, mut clos) = (vec![f64::INFINITY; lieux.len()], vec![usize::MAX; lieux.len()], vec![false; lieux.len()]);
    let mut tas = BinaryHeap::from([Tas(0.0, dep)]);
    cout[dep] = 0.0;
    while let Some(Tas(_, i)) = tas.pop() {
        if i == arr { break }
        if std::mem::replace(&mut clos[i], true) { continue }
        for &(j, d) in &suite[i] {
            if clos[j] || cout[i] + d >= cout[j] { continue }
            cout[j] = cout[i] + d;
            venu[j] = i;
            tas.push(Tas(cout[j] + lieux[j].distance(&yp) * 0.998, j));
        }
    }
    if !cout[arr].is_finite() { return None }
    let (mut r, mut i) = (vec![lieux[arr]], arr);
    while venu[i] != usize::MAX { i = venu[i]; if r.last() != Some(&lieux[i]) { r.push(lieux[i]) } }
    r.reverse();
    Some(if r.len() > 1 { r } else { vec![xp, yp] })
}

/// Ajoute des points pour que deux voisins soient à 25 m au plus : le profil d'altitude suit ainsi le terrain.
pub fn affiner(p: &[Point]) -> Vec<Point> {
    let mut r: Vec<Point> = p.first().copied().into_iter().collect();
    for w in p.windows(2) {
        let (u, v) = (w[0], w[1]);
        let n = (u.distance(&v) / 25.0).ceil().max(1.0) as usize;
        r.extend((1..=n).map(|i| { let t = i as f64 / n as f64; Point::new(u.lat + t * (v.lat - u.lat), u.lon + t * (v.lon - u.lon)) }));
    }
    r
}

/// Altitude du terrain à chaque point. En cas de trou dans les données, ce point n'en a pas.
pub fn altitudes(p: &[Point], cache: Option<&Path>, annule: &AtomicBool) -> Res<Vec<Point>> {
    let e = relief::altitudes(&p.iter().map(|p| (p.lon, p.lat)).collect::<Vec<_>>(), cache, annule)?;
    Ok(p.iter().zip(e).map(|(p, e)| Point { ele: e, ..*p }).collect())
}

#[cfg(test)]
mod essais {
    use super::*;
    /// Un carré de 1 km : la route au sud et à l'est, le sentier au nord et à l'ouest.
    fn village() -> Vec<Arc<Secteur>> {
        let x = r#"<osm>
 <node id="1" lat="42.00" lon="2.00"/>
 <node id="2" lat="42.00" lon="2.01"/>
 <node id="3" lat="42.01" lon="2.01"/>
 <node id="4" lat="42.01" lon="2.00"/>
 <way id="1">
  <nd ref="1"/>
  <nd ref="2"/>
  <nd ref="3"/>
  <tag k="highway" v="tertiary"/>
 </way>
 <way id="2">
  <nd ref="1"/>
  <nd ref="4"/>
  <nd ref="3"/>
  <tag k="highway" v="path"/>
 </way>
</osm>
"#;
        vec![Arc::new(analyser(&[x.as_bytes().to_vec()]))]
    }
    #[test]
    fn chacun_son_chemin() {
        let (v, a, b) = (village(), Point::new(42.0, 2.0), Point::new(42.01, 2.01));
        let passe = |act, e: &[Point]| chercher(a, b, act, &v, e, 300.0).unwrap()[1];
        assert_eq!(passe(Activite::Route, &[]), Point::new(42.0, 2.01));
        assert_eq!(passe(Activite::Vtt, &[]), Point::new(42.01, 2.0));
        assert_eq!(passe(Activite::Pied, &[]), Point::new(42.01, 2.0));
        // Retour en boucle : l'autre côté.
        let aller = affiner(&chercher(a, b, Activite::Pied, &v, &[], 300.0).unwrap());
        assert_eq!(passe(Activite::Pied, &aller), Point::new(42.0, 2.01));
        assert!(chercher(a, Point::new(42.1, 2.1), Activite::Pied, &v, &[], 300.0).is_none());
        assert!(aller.windows(2).all(|w| w[0].distance(&w[1]) <= 25.001));
    }
    #[test]
    fn regles() {
        let c = |l: &[(&str, &'static str)]| couts(&|k| l.iter().find(|x| x.0 == k).map(|x| x.1));
        assert_eq!(c(&[("highway", "track")]).route, 0.0);
        assert!(c(&[("highway", "track"), ("surface", "asphalt")]).route > 0.0);
        assert_eq!(c(&[("highway", "track"), ("access", "private")]), Couts::default());
        assert_eq!(c(&[("highway", "footway"), ("bicycle", "yes")]).route, 1.6);
        assert_eq!(c(&[("highway", "steps"), ("bicycle", "yes")]).vtt, 0.0);
        assert_eq!(c(&[("highway", "path"), ("sac_scale", "difficult_alpine_hiking")]).vtt, 0.0);
        assert_eq!(c(&[("highway", "residential"), ("oneway", "yes"), ("oneway:bicycle", "no")]).sens, 0);
        assert_eq!(c(&[("highway", "motorway")]), Couts::default());
    }
}
