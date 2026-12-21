//! Courbes de niveau calculées à partir de tuiles d'altitude publiques (Terrain Tiles, AWS).
use crate::{outils, zone::Zone, Res, Souci};
use rustc_hash::FxHashMap;
use std::collections::BTreeMap;
use std::f64::consts::PI;
use std::fmt::Write as _;
use std::io::Read;
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::Mutex;

#[derive(Debug, Clone, PartialEq)]
pub struct Courbe { pub ele: i64, pub genre: &'static str, pub points: Vec<(f64, f64)> } // (longitude, latitude)

impl Courbe {
    pub fn xml(c: &[Courbe]) -> (String, String) {
        let (mut noeuds, mut chemins, mut id) = (String::new(), String::new(), 90_000_000_000u64);
        for (i, x) in c.iter().enumerate() {
            let _ = write!(chemins, " <way id=\"{}\" version=\"1\">", 9_000_000_000 + i as u64);
            for q in &x.points {
                id += 1;
                let _ = writeln!(noeuds, " <node id=\"{id}\" version=\"1\" lat=\"{:.6}\" lon=\"{:.6}\"/>", q.1, q.0);
                let _ = write!(chemins, "<nd ref=\"{id}\"/>");
            }
            let _ = writeln!(chemins, "<tag k=\"ele\" v=\"{}\"/><tag k=\"contour\" v=\"elevation\"/><tag k=\"contour_ext\" v=\"elevation_{}\"/></way>", x.ele, x.genre);
        }
        (noeuds, chemins)
    }
}

const Z: u32 = 12;

fn pixel(lon: f64, lat: f64) -> (f64, f64) {
    let n = (1u64 << Z) as f64 * 256.0;
    let r = lat.clamp(-85.05, 85.05) * PI / 180.0; // limites des tuiles
    ((lon + 180.0) / 360.0 * n, (1.0 - (r.tan() + 1.0 / r.cos()).ln() / PI) / 2.0 * n)
}

pub struct Relief { larg: usize, haut: usize, x0: i64, y0: i64, alt: Vec<f32> }

impl Relief {
    pub fn charger(z: &Zone, cache: Option<&Path>, annule: &AtomicBool, av: &(dyn Fn(f64) + Sync)) -> Res<Relief> {
        let (a, b) = (pixel(z.ouest, z.nord), pixel(z.est, z.sud));
        Self::bloc(a.0 as i64 - 2, a.1 as i64 - 2, b.0 as i64 + 2, b.1 as i64 + 2, cache, annule, av)
    }

    fn position(&self, x: f64, y: f64) -> (f64, f64) {
        let n = (1u64 << Z) as f64 * 256.0;
        let (gx, gy) = (x + self.x0 as f64 + 0.5, y + self.y0 as f64 + 0.5);
        (gx / n * 360.0 - 180.0, (PI * (1.0 - 2.0 * gy / n)).sinh().atan() * 180.0 / PI)
    }

    fn bloc(x0: i64, y0: i64, x1: i64, y1: i64, cache: Option<&Path>, annule: &AtomicBool, av: &(dyn Fn(f64) + Sync)) -> Res<Relief> {
        let (larg, haut) = ((x1 - x0 + 1) as usize, (y1 - y0 + 1) as usize);
        let tuiles: Vec<(i64, i64)> = ((y0 >> 8).max(0)..=(y1 >> 8).min((1 << Z) - 1)).flat_map(|ty| ((x0 >> 8)..=(x1 >> 8)).map(move |tx| (tx, ty))).collect();
        let alt = Mutex::new(vec![f32::NAN; larg * haut]);
        let faits = AtomicUsize::new(0);
        en_parallele(&tuiles, 10, |&(tx, ty)| {
            let px = tuile(tx & ((1 << Z) - 1), ty, Z, cache, annule)?;
            if !px.is_empty() {
                let mut alt = alt.lock().unwrap();
                for j in 0..256i64 {
                    let gy = ty * 256 + j - y0;
                    if gy < 0 || gy >= haut as i64 { continue }
                    for i in 0..256i64 {
                        let gx = tx * 256 + i - x0;
                        if gx < 0 || gx >= larg as i64 { continue }
                        let k = ((j * 256 + i) * 3) as usize;
                        alt[gy as usize * larg + gx as usize] = px[k] as f32 * 256.0 + px[k + 1] as f32 + px[k + 2] as f32 / 256.0 - 32768.0;
                    }
                }
            }
            av((faits.fetch_add(1, Ordering::SeqCst) + 1) as f64 / tuiles.len() as f64);
            Ok(())
        })?;
        let mut r = Relief { larg, haut, x0, y0, alt: alt.into_inner().unwrap() };
        r.adoucir();
        Ok(r)
    }

    fn adoucir(&mut self) {
        let s = self.alt.clone();
        for y in 1..self.haut - 1 { for x in 1..self.larg - 1 {
            let mut t = 0f32;
            for j in -1i64..=1 { for i in -1i64..=1 {
                t += s[((y as i64 + j) * self.larg as i64 + x as i64 + i) as usize] * ((2 - i.abs()) * (2 - j.abs())) as f32;
            } }
            self.alt[y * self.larg + x] = t / 16.0;
        } }
    }

    /// Méthode des carrés mobiles : segments par cellule, puis chaînage par arête commune.
    pub fn courbes(&self, pas: i64, zone: &Zone, tolerance: f64, marge: usize) -> Vec<Courbe> {
        let mut niveaux: BTreeMap<i64, Vec<(usize, usize)>> = BTreeMap::new();
        let (p, larg, alt) = (pas as f32, self.larg, &self.alt);
        for y in marge..self.haut - 1 - marge { for x in marge..larg - 1 - marge {
            let k = y * larg + x;
            let (a, b, c, d) = (alt[k], alt[k + 1], alt[k + larg + 1], alt[k + larg]);
            let (mn, mx) = (a.min(b).min(c.min(d)), a.max(b).max(c.max(d)));
            if !(a + b + c + d).is_finite() || mx <= 0.0 || mx - mn >= 5000.0 { continue } // écarte la mer et les trous
            let mut n = ((mn / p).floor() as i64).max(1);
            while n as f32 * p <= mx {
                let (s, ici) = (n as f32 * p + 0.01, n);
                n += 1;
                if s <= mn || s > mx { continue }
                let (ha, hb, hc, hd) = (a >= s, b >= s, c >= s, d >= s);
                let e = [k * 2, (k + 1) * 2 + 1, (k + larg) * 2, k * 2 + 1]; // haut, droite, bas, gauche
                let t = [ha != hb, hb != hc, hc != hd, hd != ha];
                let l = niveaux.entry(ici).or_default();
                if t == [true; 4] {
                    let centre = (a + b + c + d) / 4.0 >= s;
                    if centre == ha { l.push((e[0], e[1])); l.push((e[2], e[3])) } else { l.push((e[3], e[0])); l.push((e[1], e[2])) }
                } else {
                    let mut q = (0..4).filter(|&i| t[i]).map(|i| e[i]);
                    if let (Some(un), Some(deux)) = (q.next(), q.next()) { l.push((un, deux)) }
                }
            }
        } }

        let mut sortie = Vec::new();
        for (n, segs) in niveaux {
            let (ele, s) = (n * pas, (n * pas) as f32 + 0.01);
            let genre = if ele % (pas * 10) == 0 { "major" } else if ele % (pas * 5) == 0 { "medium" } else { "minor" };
            // Une arête touche au plus deux segments.
            const RIEN: usize = usize::MAX;
            let mut voisins: FxHashMap<usize, (usize, usize)> = FxHashMap::with_capacity_and_hasher(segs.len() + 8, Default::default());
            for (i, &(a, b)) in segs.iter().enumerate() { for q in [a, b] {
                voisins.entry(q).and_modify(|v| v.1 = i).or_insert((i, RIEN));
            } }
            let mut pris = vec![false; segs.len()];
            // Lignes ouvertes d'abord (bord de carte), boucles ensuite.
            let mut departs: Vec<usize> = voisins.iter().filter(|(_, v)| v.1 == RIEN).map(|(k, _)| *k).collect();
            departs.sort_unstable();
            departs.extend(segs.iter().map(|q| q.0));
            for d in departs {
                let (mut ligne, mut bout) = (vec![d], d);
                while let Some(v) = voisins.get(&bout) {
                    let i = if !pris[v.0] { v.0 } else if v.1 != RIEN && !pris[v.1] { v.1 } else { break };
                    pris[i] = true;
                    bout = if segs[i].0 == bout { segs[i].1 } else { segs[i].0 };
                    ligne.push(bout);
                }
                // Une petite boucle est du bruit ; un petit bout ouvert se prolonge dans le bloc voisin.
                if ligne.len() < if ligne.first() == ligne.last() { 6 } else { 2 } { continue }
                let brute: Vec<_> = ligne.iter().map(|&q| self.point(q, s)).collect();
                let pts: Vec<_> = simplifier(&brute, tolerance).into_iter().map(|q| {
                    let g = self.position(q.0, q.1);
                    (g.0.max(zone.ouest).min(zone.est), g.1.max(zone.sud).min(zone.nord))
                }).collect();
                for debut in (0..pts.len() - 1).step_by(400) {
                    sortie.push(Courbe { ele, genre, points: pts[debut..=(debut + 400).min(pts.len() - 1)].to_vec() });
                }
            }
        }
        sortie
    }

    fn point(&self, arete: usize, s: f32) -> (f64, f64) {
        let k = arete / 2;
        let (x, y, a) = ((k % self.larg) as f64, (k / self.larg) as f64, self.alt[k]);
        let b = if arete % 2 == 0 { self.alt[k + 1] } else { self.alt[k + self.larg] };
        let t = ((s - a) / (b - a)) as f64;
        if arete % 2 == 0 { (x + t, y) } else { (x, y + t) }
    }
}

/// Douglas-Peucker, sans récursion.
fn simplifier(p: &[(f64, f64)], tol: f64) -> Vec<(f64, f64)> {
    let mut garde = vec![false; p.len()];
    garde[0] = true;
    garde[p.len() - 1] = true;
    let mut pile = vec![(0, p.len() - 1)];
    while let Some((a, b)) = pile.pop() {
        if b - a < 2 { continue }
        let (dx, dy) = (p[b].0 - p[a].0, p[b].1 - p[a].1);
        let n = (dx * dx + dy * dy).sqrt();
        let (mut pire, mut ou) = (0.0, a);
        for i in a + 1..b {
            let (ex, ey) = (p[i].0 - p[a].0, p[i].1 - p[a].1);
            let d = if n < 1e-9 { (ex * ex + ey * ey).sqrt() } else { (ex * dy - ey * dx).abs() / n };
            if d > pire { pire = d; ou = i }
        }
        if pire > tol { garde[ou] = true; pile.push((a, ou)); pile.push((ou, b)) }
    }
    p.iter().zip(garde).filter(|x| x.1).map(|x| *x.0).collect()
}

/// Grand morceau de carte : calcul bloc par bloc (une tuile de niveau 9, soit 2048 points de côté).
/// La mémoire reste bornée, et la pleine mer est sautée sans télécharger ses altitudes.
/// Les blocs hors du pays sont sautés aussi : OpenStreetMap n'y a rien livré.
pub fn courbes_par_blocs(zone: &Zone, contours: &[Vec<[f64; 2]>], pas: i64, tolerance: f64, cache: &Path, annule: &AtomicBool) -> Res<Vec<Courbe>> {
    let (a, b) = (pixel(zone.ouest, zone.nord), pixel(zone.est, zone.sud));
    let (x0, y0, x1, y1, n) = (a.0 as i64, a.1 as i64, b.0 as i64, b.1 as i64, 2048i64);
    let coin = |i: i64, j: i64| (i as f64 / 512.0 * 360.0 - 180.0, (PI * (1.0 - 2.0 * j as f64 / 512.0)).sinh().atan() * 180.0 / PI);
    let blocs: Vec<(i64, i64)> = (y0 / n..=y1 / n).flat_map(|j| (x0 / n..=x1 / n).map(move |i| (i, j))).filter(|&(i, j)| {
        let (u, v) = (coin(i, j), coin(i + 1, j + 1));
        Zone::new(u.0, v.1, v.0, u.1).touche(contours)
    }).collect();
    let terre = Mutex::new(Vec::new());
    en_parallele(&blocs, 8, |&(i, j)| {
        let px = tuile(i & 511, j, 9, Some(cache), annule)?;
        // Rouge × 256 + vert > 32768 : au-dessus du niveau de la mer.
        if px.chunks(3).any(|c| c[0] as u32 * 256 + c[1] as u32 > 32768) { terre.lock().unwrap().push((j, i)) }
        Ok(())
    })?;
    let mut terre = terre.into_inner().unwrap();
    terre.sort_unstable(); // même résultat d'une fois à l'autre
    let mut sortie = Vec::new();
    for (j, i) in terre {
        if annule.load(Ordering::Relaxed) { return Err(Souci::Annule) }
        // Un point de marge pour l'adoucissement ; deux blocs voisins partagent leur dernière rangée.
        let r = Relief::bloc(x0.max(i * n) - 1, y0.max(j * n) - 1, x1.min((i + 1) * n - 1) + 2, y1.min((j + 1) * n - 1) + 2, Some(cache), annule, &|_| {})?;
        sortie.extend(r.courbes(pas, zone, tolerance, 1));
    }
    Ok(sortie)
}

/// Altitude du terrain en quelques points (longitude, latitude), sans charger toute la zone.
pub fn altitudes(p: &[(f64, f64)], cache: Option<&Path>, annule: &AtomicBool) -> Res<Vec<Option<f64>>> {
    if let Some(c) = cache { std::fs::create_dir_all(c)? }
    // Quatre pixels autour de chaque point : ils peuvent tomber sur des tuiles différentes.
    let coins: Vec<_> = p.iter().map(|q| {
        let (x, y) = pixel(q.0, q.1);
        let (x, y) = (x - 0.5, y - 0.5);
        let (fx, fy) = (x - x.floor(), y - y.floor());
        [(0, 0, (1.0 - fx) * (1.0 - fy)), (1, 0, fx * (1.0 - fy)), (0, 1, (1.0 - fx) * fy), (1, 1, fx * fy)].map(|(i, j, w)| (x.floor() as i64 + i, y.floor() as i64 + j, w))
    }).collect();
    let voulues: Vec<_> = coins.iter().flatten().map(|c| (c.0 >> 8, c.1 >> 8)).collect::<std::collections::BTreeSet<_>>().into_iter().collect();
    let tuiles = Mutex::new(FxHashMap::default());
    en_parallele(&voulues, 10, |&(x, y)| {
        let d = if (0..1 << Z).contains(&y) { tuile(x & ((1 << Z) - 1), y, Z, cache, annule)? } else { Vec::new() };
        tuiles.lock().unwrap().insert((x, y), d);
        Ok(())
    })?;
    let tuiles = tuiles.into_inner().unwrap();
    Ok(coins.iter().map(|c| c.iter().try_fold(0.0, |e, &(x, y, w)| {
        let k = (((y & 255) * 256 + (x & 255)) * 3) as usize;
        let d = tuiles[&(x >> 8, y >> 8)].get(k..k + 3)?;
        Some(e + w * (d[0] as f64 * 256.0 + d[1] as f64 + d[2] as f64 / 256.0 - 32768.0))
    })).collect())
}

/// Traite une liste avec `n` fils au plus ; s'arrête à la première erreur.
pub(crate) fn en_parallele<T: Sync>(liste: &[T], n: usize, f: impl Fn(&T) -> Res<()> + Sync) -> Res<()> {
    let suivant = AtomicUsize::new(0);
    let erreur: Mutex<Option<Souci>> = Mutex::new(None);
    std::thread::scope(|t| for _ in 0..n.min(liste.len()) { t.spawn(|| loop {
        let i = suivant.fetch_add(1, Ordering::SeqCst);
        if i >= liste.len() || erreur.lock().unwrap().is_some() { break }
        if let Err(e) = f(&liste[i]) { erreur.lock().unwrap().get_or_insert(e); }
    }); });
    erreur.into_inner().unwrap().map_or(Ok(()), Err)
}

/// Pixels rouge, vert, bleu d'une tuile ; vide s'il n'y a pas d'altitude à cet endroit.
fn tuile(x: i64, y: i64, z: u32, cache: Option<&Path>, annule: &AtomicBool) -> Res<Vec<u8>> {
    let url = format!("https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png");
    let local = cache.map(|c| c.join(format!("{z}-{x}-{y}.png")));
    if let Some(px) = local.as_ref().and_then(|l| std::fs::read(l).ok()).and_then(|d| pixels(&d)) { return Ok(px) }
    for essai in 0..5u64 {
        if annule.load(Ordering::Relaxed) { return Err(Souci::Annule) }
        match outils::web().get(&url).call() {
            Err(ureq::Error::Status(403 | 404, _)) => return Ok(Vec::new()), // pas d'altitude ici : ni relief, ni erreur
            Ok(r) => {
                let mut d = Vec::new();
                if r.into_reader().read_to_end(&mut d).is_ok() {
                    if let Some(px) = pixels(&d) {
                        if let Some(l) = &local { ecrire_entier(l, &d) }
                        return Ok(px);
                    }
                }
            }
            Err(_) => {}
        }
        outils::pause(annule, essai * 2 + 1)?;
    }
    Err(Souci::new("Le relief n'a pas pu être téléchargé. Réessaie, ou désactive les courbes de niveau."))
}

/// Le fichier n'apparaît que complet, même si deux fils l'écrivent en même temps.
pub fn ecrire_entier(f: &Path, d: &[u8]) {
    static N: AtomicU64 = AtomicU64::new(0);
    let t = f.with_extension(format!("tmp{}-{}", std::process::id(), N.fetch_add(1, Ordering::Relaxed)));
    if std::fs::write(&t, d).and_then(|_| std::fs::rename(&t, f)).is_err() { let _ = std::fs::remove_file(&t); }
}

fn pixels(d: &[u8]) -> Option<Vec<u8>> {
    let mut dec = png::Decoder::new(d);
    dec.set_transformations(png::Transformations::EXPAND | png::Transformations::STRIP_16);
    let mut r = dec.read_info().ok()?;
    let mut t = vec![0; r.output_buffer_size()];
    let i = r.next_frame(&mut t).ok()?;
    if i.width != 256 || i.height != 256 { return None }
    let n = i.color_type.samples();
    t.truncate(i.buffer_size());
    Some(match n {
        3 => t,
        4 => t.chunks(4).flat_map(|c| [c[0], c[1], c[2]]).collect(),
        _ => t.chunks(n).flat_map(|c| [c[0]; 3]).collect(),
    })
}

#[cfg(test)]
mod essais {
    use super::*;
    /// Un cône de 100 m : des cercles fermés, tous les 10 m.
    #[test]
    fn cone() {
        let n = 101;
        let alt = (0..n * n).map(|k| 100.0 - (((k % n) as f32 - 50.0).powi(2) + ((k / n) as f32 - 50.0).powi(2)).sqrt() * 2.0).collect();
        let r = Relief { larg: n, haut: n, x0: 500_000, y0: 380_000, alt };
        let c = r.courbes(10, &Zone::new(-180.0, -85.0, 180.0, 85.0), 0.12, 0);
        let fermees: Vec<_> = c.iter().filter(|c| c.points.first() == c.points.last()).collect();
        assert_eq!(fermees.iter().map(|c| c.ele).filter(|e| *e >= 10).count(), 9);
        assert!(c.iter().any(|c| c.ele == 50 && c.genre == "medium"));
    }
}
