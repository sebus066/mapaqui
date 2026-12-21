//! Format FIT de Garmin : écriture d'un parcours (« course »), lecture d'un parcours ou d'une activité.
use crate::trace::{tout_ou_rien, Activite, Allure, Point, Trace};
use crate::{Res, Souci};

const EPOQUE: u64 = 631_065_600; // 31 décembre 1989, 0 h UTC
const DEMI: f64 = 2_147_483_648.0 / 180.0;

pub fn crc(d: &[u8]) -> u16 {
    const T: [u16; 16] = [0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401, 0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400];
    d.iter().flat_map(|b| [b & 15, b >> 4]).fold(0, |c, q| (c >> 4) ^ T[(c & 15) as usize] ^ T[q as usize])
}

pub fn est_fit(d: &[u8]) -> bool { d.len() > 12 && &d[8..12] == b".FIT" }

pub fn ecrire(t: &Trace, a: Activite, allure: Allure) -> Vec<u8> {
    let mut d: Vec<u8> = Vec::new();
    macro_rules! n { ($($x:expr),*) => { $( d.extend_from_slice(&$x.to_le_bytes()); )* } }
    /// Définition : numéro local, message, champs (numéro, taille, type).
    fn def(d: &mut Vec<u8>, local: u8, message: u16, champs: &[[u8; 3]]) {
        d.extend([0x40 | local, 0, 0]);
        d.extend(message.to_le_bytes());
        d.push(champs.len() as u8);
        for c in champs { d.extend(c) }
    }
    let demi = |x: f64| (x * DEMI).round() as i32; // une conversion trop grande s'arrête à la limite
    let debut = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|x| x.as_secs().saturating_sub(EPOQUE)).unwrap_or(0) as u32;
    let (temps, cumul, den) = (t.temps(allure), t.cumul(), t.denivele());
    let duree = temps.last().copied().unwrap_or(0.0).ceil() as u32;

    def(&mut d, 0, 0, &[[0, 1, 0x00], [1, 2, 0x84], [2, 2, 0x84], [3, 4, 0x8C], [4, 4, 0x86]]);
    d.extend([0, 6]); // parcours
    n!(255u16, 1u16, debut, debut);

    let mut nom = Vec::new();
    for c in t.nom.chars() { if nom.len() + c.len_utf8() > 47 { break } nom.extend(c.encode_utf8(&mut [0; 4]).bytes()) }
    nom.resize(48, 0);
    def(&mut d, 1, 31, &[[5, 48, 0x07], [4, 1, 0x00], [7, 1, 0x00]]);
    d.push(1); d.extend(nom); d.extend(a.sport());

    def(&mut d, 2, 19, &[[253, 4, 0x86], [2, 4, 0x86], [3, 4, 0x85], [4, 4, 0x85], [5, 4, 0x85], [6, 4, 0x85], [7, 4, 0x86], [8, 4, 0x86], [9, 4, 0x86], [21, 2, 0x84], [22, 2, 0x84], [254, 2, 0x84], [0, 1, 0x00], [1, 1, 0x00]]);
    d.push(2);
    n!(debut + duree, debut);
    for p in [t.points.first(), t.points.last()] { let p = p.copied().unwrap_or(Point::new(0.0, 0.0)); n!(demi(p.lat), demi(p.lon)); }
    n!(duree.saturating_mul(1000), duree.saturating_mul(1000), (cumul.last().copied().unwrap_or(0.0) * 100.0) as u32);
    n!(den.map_or(0xFFFF, |x| x.0 as u16), den.map_or(0xFFFF, |x| x.1 as u16), 0u16);
    d.extend([9, 1]);

    def(&mut d, 3, 21, &[[253, 4, 0x86], [0, 1, 0x00], [1, 1, 0x00], [4, 1, 0x02]]);
    d.push(3); n!(debut); d.extend([0, 0, 0]);
    def(&mut d, 4, 20, &[[253, 4, 0x86], [0, 4, 0x85], [1, 4, 0x85], [2, 2, 0x84], [5, 4, 0x86]]);
    for (i, p) in t.points.iter().enumerate() {
        d.push(4);
        n!(debut + temps[i] as u32, demi(p.lat), demi(p.lon), p.ele.map_or(0xFFFF, |e| ((e + 500.0) * 5.0).round() as u16), (cumul[i] * 100.0) as u32);
    }
    d.push(3); n!(debut + duree); d.extend([0, 4, 0]);

    let mut f = vec![14, 0x20];
    f.extend(2132u16.to_le_bytes()); f.extend((d.len() as u32).to_le_bytes()); f.extend(b".FIT");
    f.extend(crc(&f).to_le_bytes());
    f.extend(d);
    f.extend(crc(&f).to_le_bytes());
    f
}

/// Type du fichier (4 : activité, 6 : parcours…), lu dans le premier message. `None` si ce n'est pas un FIT lisible.
pub fn genre(b: &[u8]) -> Option<u8> {
    if !est_fit(b) || b[0] < 12 { return None }
    let i = b[0] as usize;
    let e = b.get(i..i + 6)?;
    if e[0] & 0xC0 != 0x40 || e[3] != 0 || e[4] != 0 { return None }
    let champs = b.get(i + 6..i + 6 + 3 * e[5] as usize)?;
    let mut o = i + 6 + champs.len();
    if e[0] & 0x20 != 0 { o += 1 + 3 * *b.get(o)? as usize }
    o += 1; // en-tête du message de données
    for c in champs.chunks(3) { if c[0] == 0 { return b.get(o).copied() } o += c[1] as usize }
    None
}

pub fn lire(b: &[u8], defaut: &str) -> Res<Trace> {
    let casse = || Souci::new("Ce fichier FIT est abîmé ou incomplet.");
    if b.len() < 14 || b[0] < 12 { return Err(casse()) }
    let le = |o: usize, n: usize, gros: bool| (0..n).fold(0u64, |v, k| v | (b[o + k] as u64) << (8 * if gros { n - 1 - k } else { k }));
    let mut i = b[0] as usize;
    let fin = b.len().min(i + le(4, 4, false) as usize);
    #[derive(Default, Clone)]
    struct Def { message: u16, gros: bool, champs: Vec<(i32, usize)>, taille: usize }
    let mut defs: [Option<Def>; 16] = Default::default();
    let (mut points, mut nom) = (Vec::new(), String::new());
    while i < fin {
        let t = b[i];
        i += 1;
        if t & 0x80 == 0 && t & 0x40 != 0 {
            if i + 5 > fin { return Err(casse()) }
            let mut x = Def { gros: b[i + 1] == 1, ..Default::default() };
            x.message = le(i + 2, 2, x.gros) as u16;
            let mut n = b[i + 4] as usize;
            i += 5;
            if i + 3 * n > fin { return Err(casse()) }
            x.champs.extend(b[i..i + 3 * n].chunks(3).map(|c| (c[0] as i32, c[1] as usize)));
            i += 3 * n;
            if t & 0x20 != 0 { // champs ajoutés par des applications : on les saute
                if i >= fin { return Err(casse()) }
                n = b[i] as usize;
                i += 1;
                if i + 3 * n > fin { return Err(casse()) }
                x.champs.extend(b[i..i + 3 * n].chunks(3).map(|c| (-1, c[1] as usize)));
                i += 3 * n;
            }
            x.taille = x.champs.iter().map(|c| c.1).sum();
            defs[(t & 15) as usize] = Some(x);
            continue;
        }
        let x = defs[(if t & 0x80 != 0 { t >> 5 & 3 } else { t & 15 }) as usize].as_ref().filter(|x| i + x.taille <= fin).ok_or_else(casse)?;
        let (mut o, mut la, mut lo, mut alt) = (i, None, None, None);
        for &(c, n) in &x.champs {
            match (x.message, c, n) {
                (20, 0, 4) => la = Some(le(o, 4, x.gros) as u32 as i32),
                (20, 1, 4) => lo = Some(le(o, 4, x.gros) as u32 as i32),
                (20, 2, 2) if alt.is_none() => { let v = le(o, 2, x.gros); if v != 0xFFFF { alt = Some(v as f64 / 5.0 - 500.0) } }
                (20, 78, 4) => { let v = le(o, 4, x.gros); if v != 0xFFFF_FFFF { alt = Some(v as f64 / 5.0 - 500.0) } }
                (31, 5, _) => nom = String::from_utf8_lossy(b[o..o + n].split(|c| *c == 0).next().unwrap_or_default()).into_owned(),
                _ => {}
            }
            o += n;
        }
        i += x.taille;
        if let (Some(la), Some(lo)) = (la, lo) { if la != i32::MAX && lo != i32::MAX { points.push(Point { lat: la as f64 / DEMI, lon: lo as f64 / DEMI, ele: alt }) } }
    }
    if points.len() < 2 { return Err(Souci::new("Ce fichier ne contient aucun tracé.")) }
    tout_ou_rien(&mut points);
    Ok(Trace { nom: if nom.is_empty() { defaut.into() } else { nom }, points })
}
