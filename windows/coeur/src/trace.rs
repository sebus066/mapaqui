//! Un tracé : lecture et écriture GPX et FIT, distance, dénivelé, durée. Mêmes règles que `Trace.swift`.
use crate::{chemins, fit, Res, Souci};
use quick_xml::events::Event;
use serde::{Deserialize, Serialize};
use std::path::Path;
use std::sync::atomic::AtomicBool;

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Point { pub lat: f64, pub lon: f64, #[serde(default)] pub ele: Option<f64> }
impl Point {
    pub fn new(lat: f64, lon: f64) -> Point { Point { lat, lon, ele: None } }
    /// Mètres. Formule plane : exacte à mieux que 0,1 % entre deux points proches.
    pub fn distance(&self, p: &Point) -> f64 {
        let mut dl = p.lon - self.lon;
        if dl > 180.0 { dl -= 360.0 } else if dl < -180.0 { dl += 360.0 }
        (dl * 111_320.0 * ((self.lat + p.lat) / 2.0).to_radians().cos()).hypot((p.lat - self.lat) * 111_195.0)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Activite { Pied, Route, Vtt }
impl Activite {
    /// Sport et sous-sport de Garmin : randonnée, cyclisme sur route, VTT.
    pub(crate) fn sport(self) -> [u8; 2] { match self { Activite::Pied => [17, 0], Activite::Route => [2, 7], Activite::Vtt => [2, 8] } }
    /// Rythme habituel, tant que l'utilisateur n'a pas donné le sien.
    pub fn allure(self) -> Allure { let [plat, montee] = match self { Activite::Pied => [4.5, 500.0], Activite::Route => [22.0, 800.0], Activite::Vtt => [13.0, 550.0] }; Allure { plat, montee } }
    /// Longueur proposée pour une boucle automatique, et la plus grande permise, en km.
    pub fn boucle(self) -> (f64, f64) { match self { Activite::Pied => (10.0, 40.0), Activite::Route => (50.0, 120.0), Activite::Vtt => (25.0, 80.0) } }
}

/// Vitesse sur le plat (km/h) et montée (mètres par heure), pour la durée estimée.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Allure { pub plat: f64, pub montee: f64 }

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Trace { pub nom: String, pub points: Vec<Point> }

impl Trace {
    /// Distance depuis le départ, en mètres, pour chaque point.
    pub fn cumul(&self) -> Vec<f64> { self.additionner(|a, b| a.distance(b)) }
    pub fn distance(&self) -> f64 { self.cumul().last().copied().unwrap_or(0.0) }
    fn additionner(&self, f: impl Fn(&Point, &Point) -> f64) -> Vec<f64> {
        let mut d = 0.0;
        self.points.iter().enumerate().map(|(i, p)| { if i > 0 { d += f(&self.points[i - 1], p) } d }).collect()
    }
    /// Montée et descente cumulées. On ne compte un changement de sens qu'au-delà de 5 m, sinon le bruit s'additionne.
    pub fn denivele(&self) -> Option<(f64, f64)> {
        let e: Vec<f64> = self.points.iter().map(|p| p.ele).collect::<Option<_>>()?;
        if e.len() < 2 { return None }
        let (mut haut, mut bas, mut r) = (0.0, 0.0, e[0]);
        for x in e { if x - r >= 5.0 { haut += x - r; r = x } else if r - x >= 5.0 { bas += r - x; r = x } }
        Some((haut, bas))
    }
    /// Secondes depuis le départ, pour chaque point. Le temps de montée s'ajoute à celui du plat.
    pub fn temps(&self, a: Allure) -> Vec<f64> {
        let (v, vm) = (a.plat.max(0.5), a.montee.max(50.0));
        self.additionner(|p, q| p.distance(q) / (v / 3.6) + p.ele.zip(q.ele).map_or(0.0, |(a, b)| (b - a).max(0.0)) / (vm / 3600.0))
    }

    /// Ouvre un GPX ou un FIT. Rend aussi le nombre de tracés laissés de côté (on garde le plus long).
    pub fn lire(f: &Path) -> Res<(Trace, usize)> {
        let court = |x: Option<&std::ffi::OsStr>| x.unwrap_or_default().to_string_lossy().into_owned();
        if crate::outils::taille(f) > 200_000_000 { return Err(Souci::new("Ce fichier est trop gros pour être un tracé.")) }
        let d = std::fs::read(f).map_err(|_| Souci::new(format!("Le fichier « {} » ne s'ouvre pas.", court(f.file_name()))))?;
        Self::decoder(&d, &court(f.file_stem()))
    }
    pub fn decoder(d: &[u8], nom: &str) -> Res<(Trace, usize)> { if fit::est_fit(d) { Ok((fit::lire(d, nom)?, 0)) } else { lire_gpx(d, nom) } }

    /// Fichier FIT à envoyer. Un parcours FIT part tel quel, avec ses éventuelles indications de virage.
    pub fn pour_appareil(f: &Path, a: Activite, annule: &AtomicBool) -> Res<(String, Vec<u8>)> {
        let mut t = Self::lire(f)?.0;
        let d = std::fs::read(f)?;
        if fit::genre(&d) == Some(6) { return Ok((t.nom, d)) }
        if t.points[0].ele.is_none() {
            match chemins::altitudes(&t.points, None, annule) { Ok(p) => t.points = p, Err(Souci::Annule) => return Err(Souci::Annule), Err(_) => {} }
        }
        Ok((t.nom.clone(), fit::ecrire(&t, a, a.allure())))
    }

    pub fn gpx(&self) -> Vec<u8> {
        use std::fmt::Write;
        let nom: String = self.nom.chars().filter(|c| !c.is_control()).collect::<String>().replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;");
        let mut s = format!("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"Mapaqui\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n<metadata><name>{nom}</name></metadata>\n<trk><name>{nom}</name><trkseg>\n");
        for p in &self.points {
            let _ = write!(s, "<trkpt lat=\"{:.7}\" lon=\"{:.7}\">", p.lat, p.lon);
            if let Some(e) = p.ele { let _ = write!(s, "<ele>{e:.1}</ele>"); }
            s += "</trkpt>\n";
        }
        (s + "</trkseg></trk>\n</gpx>\n").into_bytes()
    }
}

/// Une seule altitude manquante rendrait le profil faux : on les recalculera toutes.
pub(crate) fn tout_ou_rien(p: &mut [Point]) { if p.iter().any(|x| x.ele.is_none()) { for x in p { x.ele = None } } }

/// UTF-8 le plus souvent ; UTF-16 et latin 1 chez de vieux logiciels.
fn texte(d: &[u8]) -> String {
    let u16s = |gros: bool| String::from_utf16_lossy(&d[2..].chunks_exact(2).map(|c| if gros { u16::from_be_bytes([c[0], c[1]]) } else { u16::from_le_bytes([c[0], c[1]]) }).collect::<Vec<_>>());
    if d.starts_with(&[0xFF, 0xFE]) { return u16s(false) }
    if d.starts_with(&[0xFE, 0xFF]) { return u16s(true) }
    match std::str::from_utf8(d) { Ok(s) => s.trim_start_matches('\u{feff}').into(), Err(_) => d.iter().map(|o| *o as char).collect() }
}

fn lire_gpx(d: &[u8], defaut: &str) -> Res<(Trace, usize)> {
    let s = texte(d);
    let mut r = quick_xml::Reader::from_str(&s);
    r.config_mut().expand_empty_elements = true;
    let (mut traces, mut points, mut nom, mut nom_fichier) = (Vec::<Trace>::new(), Vec::new(), String::new(), String::new());
    let (mut chemin, mut t, mut p, mut entier) = (Vec::<String>::new(), String::new(), None::<Point>, false);
    loop {
        match r.read_event() {
            Ok(Event::Start(e)) => {
                let n = e.local_name().as_ref().to_string();
                t.clear();
                if n == "trk" || n == "rte" { points = Vec::new(); nom.clear() }
                if n == "trkpt" || n == "rtept" {
                    let v = |k: &str| e.try_get_attribute(k).ok().flatten().and_then(|a| a.value.trim().parse::<f64>().ok());
                    p = v("lat").zip(v("lon")).filter(|(a, o)| a.abs() <= 90.0 && o.abs() <= 180.0).map(|(a, o)| Point::new(a, o));
                }
                chemin.push(n);
            }
            Ok(Event::Text(x)) => t += &x,
            Ok(Event::CData(x)) => t += &x,
            Ok(Event::GeneralRef(x)) => match x.resolve_char_ref() {
                Ok(Some(c)) => t.push(c),
                _ => t += quick_xml::escape::resolve_predefined_entity(&x).unwrap_or(""),
            },
            Ok(Event::End(_)) => {
                let n = chemin.pop().unwrap_or_default();
                let (v, parent) = (t.trim(), chemin.last().map(String::as_str).unwrap_or_default());
                match n.as_str() {
                    "ele" => if let Some(p) = &mut p { p.ele = v.parse().ok().filter(|e: &f64| e.is_finite()) },
                    "name" if parent == "trk" || parent == "rte" => nom = v.into(),
                    "name" if parent == "metadata" || parent == "gpx" => nom_fichier = v.into(),
                    "trkpt" | "rtept" => points.extend(p.take()),
                    "trk" | "rte" => traces.push(Trace { nom: nom.clone(), points: std::mem::take(&mut points) }),
                    "gpx" => entier = true,
                    _ => {}
                }
                t.clear();
            }
            Ok(Event::Eof) | Err(_) => break,
            Ok(_) => {}
        }
    }
    // Un fichier coupé garde ses tracés complets ; un fichier d'un autre genre est refusé.
    if !entier && traces.is_empty() { return Err(Souci::new("Ce fichier n'est pas un tracé GPX ou FIT lisible.")) }
    traces.retain(|t| t.points.len() > 1);
    let n = traces.len();
    let Some(mut t) = traces.into_iter().max_by(|a, b| a.distance().total_cmp(&b.distance())) else { return Err(Souci::new("Ce fichier ne contient aucun tracé.")) };
    if t.nom.is_empty() { t.nom = if nom_fichier.is_empty() { defaut.into() } else { nom_fichier } }
    tout_ou_rien(&mut t.points);
    Ok((t, n - 1))
}

#[cfg(test)]
mod essais {
    use super::*;
    fn trace() -> Trace { Trace { nom: "Tour d'été & <essai>".into(), points: (0..200).map(|i| Point { lat: 42.8 + i as f64 * 1e-4, lon: 2.5 - i as f64 * 2e-4, ele: Some(300.0 + (i as f64 / 10.0).sin() * 60.0) }).collect() } }
    #[test]
    fn aller_et_retour() {
        let t = trace();
        for a in [Activite::Pied, Activite::Route, Activite::Vtt] {
            let d = fit::ecrire(&t, a, a.allure());
            assert_eq!(fit::genre(&d), Some(6));
            assert_eq!(fit::crc(&d), 0); // le contrôle porte sur tout le fichier
            let (u, _) = Trace::decoder(&d, "x").unwrap();
            assert_eq!((u.nom.as_str(), u.points.len()), (t.nom.as_str(), 200));
            assert!((u.distance() - t.distance()).abs() < 1.0);
            assert!(u.points.iter().zip(&t.points).all(|(a, b)| a.distance(b) < 0.05 && (a.ele.unwrap() - b.ele.unwrap()).abs() < 0.11));
        }
        let (u, n) = Trace::decoder(&t.gpx(), "x").unwrap();
        assert_eq!((u.nom.as_str(), u.points.len(), n), (t.nom.as_str(), 200, 0));
        assert!((u.denivele().unwrap().0 - t.denivele().unwrap().0).abs() < 1.0);
    }
    #[test]
    fn fichiers_venus_d_ailleurs() {
        let l = |s: &str| Trace::decoder(s.as_bytes(), "fichier");
        let pt = |a: f64, e: &str| format!("<g:trkpt lon='2.5' lat='{a}'>{e}</g:trkpt>");
        let (t, n) = l(&format!("<g:gpx xmlns:g='x'><g:metadata><g:name><![CDATA[Le <tour>]]></g:name></g:metadata><g:trk><g:trkseg>{}{}</g:trkseg></g:trk><g:trk><g:name>Long &#233;t&eacute; &amp; co</g:name><g:trkseg>{}{}</g:trkseg></g:trk></g:gpx>",
            pt(42.0, ""), pt(42.1, ""), pt(42.0, "<g:ele>10</g:ele>"), pt(42.5, ""))).unwrap();
        assert_eq!((t.nom.as_str(), t.points.len(), n, t.points[0].ele), ("Long ét & co", 2, 1, None));
        assert_eq!(l("<gpx><rte><rtept lat=\"1\" lon=\"2\"/><rtept lat=\"1.1\" lon=\"2\"/></rte></gpx>").unwrap().0.nom, "fichier");
        for x in ["", "bonjour", "<html><body/></html>", "<gpx></gpx>", "<gpx><trk><trkseg><trkpt lat='99' lon='2'/></trkseg></trk></gpx>"] { assert!(l(x).is_err(), "{x}") }
        let latin: Vec<u8> = "<?xml version='1.0' encoding='ISO-8859-1'?><gpx><trk><name>Forêt</name><trkpt lat='1' lon='2'/><trkpt lat='1.1' lon='2'/></trk></gpx>".chars().map(|c| c as u8).collect();
        assert_eq!(Trace::decoder(&latin, "x").unwrap().0.nom, "Forêt");
    }
    #[test]
    fn fit_abime() {
        let d = fit::ecrire(&trace(), Activite::Vtt, Activite::Vtt.allure());
        for n in 0..d.len() { let _ = Trace::decoder(&d[..n], "x"); } // jamais d'arrêt brutal
        for i in 0..d.len().min(400) { let mut e = d.clone(); e[i] ^= 0xFF; let _ = Trace::decoder(&e, "x"); let _ = fit::genre(&e); }
    }
}
