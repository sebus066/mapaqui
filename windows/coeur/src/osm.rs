//! Télécharge OpenStreetMap par morceaux, puis fusionne sans doublon.
use crate::{outils, zone::Zone, Etape, Res, Souci, Suivi};
use std::collections::HashSet;
use std::io::{Read, Write};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;

pub fn telecharger(zone: &Zone, s: &Suivi) -> Res<Vec<Vec<u8>>> {
    let m = zone.morceaux(0.065);
    let (suivant, faits) = (AtomicUsize::new(0), AtomicUsize::new(0));
    let sortie: Mutex<Vec<Option<Res<Vec<Vec<u8>>>>>> = Mutex::new(m.iter().map(|_| None).collect());
    let echec = std::sync::atomic::AtomicBool::new(false);
    // Deux requêtes à la fois au plus, par respect pour le serveur d'OpenStreetMap.
    std::thread::scope(|t| for _ in 0..2 { t.spawn(|| loop {
        let i = suivant.fetch_add(1, Ordering::SeqCst);
        if i >= m.len() || echec.load(Ordering::Relaxed) { break }
        let r = morceau(&m[i], 0, s);
        if r.is_err() { echec.store(true, Ordering::Relaxed) }
        sortie.lock().unwrap()[i] = Some(r);
        s.dire(Etape::Donnees, (faits.fetch_add(1, Ordering::SeqCst) + 1) as f64 / m.len() as f64);
    }); });
    let mut tout = Vec::new();
    for r in sortie.into_inner().unwrap().into_iter().flatten() { tout.extend(r?) }
    Ok(tout)
}

fn morceau(z: &Zone, niveau: u32, s: &Suivi) -> Res<Vec<Vec<u8>>> {
    let url = format!("https://api.openstreetmap.org/api/0.6/map?bbox={:.6},{:.6},{:.6},{:.6}", z.ouest, z.sud, z.est, z.nord);
    let mut essai = 0;
    loop {
        s.verifier()?;
        let mut code = 0;
        match outils::web().get(&url).call() {
            Ok(r) => {
                let mut d = Vec::new();
                if r.into_reader().read_to_end(&mut d).is_ok() && !d.is_empty() { return Ok(vec![d]) }
            }
            Err(ureq::Error::Status(c, _)) => code = c,
            Err(_) if essai >= 2 => return Err(Souci::new("OpenStreetMap ne répond pas. Vérifie ta connexion Internet, puis réessaie.")),
            Err(_) => {}
        }
        // 400 : trop d'objets dans le morceau, on le coupe en quatre.
        if code == 400 && niveau < 4 {
            let mut tout = Vec::new();
            for q in z.morceaux((z.est - z.ouest).max(z.nord - z.sud) / 2.0 + 1e-9) { tout.extend(morceau(&q, niveau + 1, s)?) }
            return Ok(tout);
        }
        essai += 1;
        if essai > 3 { return Err(Souci::new(format!("Le serveur OpenStreetMap refuse la demande pour le moment (code {code}). Réessaie dans quelques minutes."))) }
        outils::pause(s.annule, essai * 4)?;
    }
}

/// Le serveur écrit un élément principal par ligne, décalé d'une seule espace.
pub fn fusionner(morceaux: &[Vec<u8>], z: &Zone, noeuds: &str, chemins: &str, sortie: &mut impl Write) -> Res<usize> {
    let mut vus: HashSet<(usize, Vec<u8>)> = HashSet::new();
    let mut sections = [Vec::new(), Vec::new(), Vec::new()];
    const TETES: [&[u8]; 3] = [b" <node id=\"", b" <way id=\"", b" <relation id=\""];
    for d in morceaux {
        let mut garder: Option<usize> = None;
        for ligne in d.split(|o| *o == 10) {
            if ligne.len() < 3 || ligne[0] != b' ' { continue }
            if ligne[1] == b'<' && ligne[2] != b'/' { // début d'élément
                garder = TETES.iter().position(|t| ligne.starts_with(t)).filter(|&g| {
                    let id = ligne[TETES[g].len()..].iter().take_while(|o| **o != b'"').copied().collect();
                    vus.insert((g, id))
                });
            }
            if let Some(g) = garder { sections[g].extend_from_slice(ligne); sections[g].push(10) }
        }
    }
    if sections[1].is_empty() { return Err(Souci::new("Cette zone ne contient aucune donnée OpenStreetMap.")) }
    sortie.write_all(b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<osm version=\"0.6\">\n")?;
    writeln!(sortie, " <bounds minlat=\"{:.7}\" minlon=\"{:.7}\" maxlat=\"{:.7}\" maxlon=\"{:.7}\"/>", z.sud, z.ouest, z.nord, z.est)?;
    for p in [&sections[0][..], noeuds.as_bytes(), &sections[1], chemins.as_bytes(), &sections[2], b"</osm>\n"] { sortie.write_all(p)? }
    Ok(vus.len())
}

/// Vrai si la plupart des noms sont écrits en alphabet latin, d'après le fichier OpenStreetMap.
pub fn est_latin(morceaux: &[Vec<u8>]) -> bool {
    let (mut latins, mut autres) = (0, 0);
    let motif = b"<tag k=\"name\" v=\"";
    for d in morceaux {
        for l in d.split(|o| *o == 10) {
            if latins + autres >= 5000 { break }
            let Some(p) = l.windows(motif.len()).position(|w| w == motif) else { continue };
            let v = &l[p + motif.len()..];
            let v = String::from_utf8_lossy(&v[..v.iter().position(|o| *o == b'"').unwrap_or(v.len())]).into_owned();
            let lettres: Vec<u32> = v.chars().filter(|c| c.is_alphabetic()).map(|c| c as u32).collect();
            if lettres.is_empty() { continue }
            if lettres.iter().filter(|&&c| c > 0x24F && !(0x1E00..=0x1EFF).contains(&c)).count() * 2 > lettres.len() { autres += 1 } else { latins += 1 }
        }
    }
    autres * 3 <= latins + autres
}

#[cfg(test)]
mod essais {
    use super::*;
    #[test]
    fn sans_doublon() {
        let a = b"<osm>\n <bounds a=\"1\"/>\n <node id=\"1\" lat=\"0\"/>\n <node id=\"2\">\n  <tag k=\"name\" v=\"A\"/>\n </node>\n <way id=\"1\">\n  <nd ref=\"1\"/>\n </way>\n</osm>\n".to_vec();
        let mut s = Vec::new();
        assert_eq!(fusionner(&[a.clone(), a], &Zone::new(0.0, 0.0, 1.0, 1.0), "N\n", "C\n", &mut s).unwrap(), 3);
        let t = String::from_utf8(s).unwrap();
        assert_eq!(t.matches("<node").count(), 2);
        assert_eq!(t.matches("</way>\nC\n</osm>").count(), 1);
    }
    #[test]
    fn alphabets() {
        let l = |s: &str| format!("  <tag k=\"name\" v=\"{s}\"/>\n").into_bytes();
        assert!(est_latin(&[l("Forêt")]));
        assert!(!est_latin(&[l("Αθήνα")]));
    }
}
