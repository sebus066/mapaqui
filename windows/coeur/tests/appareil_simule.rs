//! Protections essayées sur une montre MTP simulée en mémoire et sur un faux disque Garmin.
use std::io::{Read, Write};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use topo_coeur::{appareil::*, fit, trace::*, CarteFaite, Res, Souci};

type Fichiers = Arc<Mutex<Vec<(String, Vec<u8>)>>>;
#[derive(Clone)]
struct Fausse { fichiers: Fichiers, marque: Marque, libre: u64, coupe: bool, tronque: bool }
impl Mtp for Fausse {
    fn marque(&self) -> Marque { self.marque }
    fn modele(&self) -> String { "Forerunner 965".into() }
    fn place(&self) -> Res<(u64, u64)> { Ok((32_000_000_000, self.libre)) }
    fn lister(&self) -> Res<Vec<Objet>> { Ok(self.fichiers.lock().unwrap().iter().filter(|f| !f.0.contains('/')).map(|f| Objet { id: f.0.clone(), nom: f.0.clone(), octets: f.1.len() as u64 }).collect()) }
    /// « Courses/x.fit » : fichier d'un sous-dossier ; « Courses/ » : dossier vide.
    fn lister_dans(&self, d: &str) -> Res<Option<Vec<Objet>>> {
        let (l, d) = (self.fichiers.lock().unwrap(), format!("{d}/"));
        if !l.iter().any(|f| f.0.starts_with(&d)) { return Ok(None) }
        Ok(Some(l.iter().filter_map(|f| f.0.strip_prefix(&d).filter(|n| !n.is_empty()).map(|n| Objet { id: f.0.clone(), nom: n.into(), octets: f.1.len() as u64 })).collect()))
    }
    fn lire(&self, o: &Objet, v: &mut dyn Write, av: &mut dyn FnMut(u64) -> Res<()>) -> Res<()> {
        let d = self.fichiers.lock().unwrap().iter().find(|f| f.0 == o.id).unwrap().1.clone();
        let n = if self.coupe { d.len() / 2 } else { d.len() };
        v.write_all(&d[..n])?;
        av(n as u64)?;
        if self.coupe { Err(Souci::new("câble")) } else { Ok(()) }
    }
    fn ecrire(&self, dossier: Option<&str>, nom: &str, n: u64, de: &mut dyn Read, av: &mut dyn FnMut(u64) -> Res<()>) -> Res<()> {
        let mut d = Vec::new();
        de.read_to_end(&mut d)?;
        assert_eq!(d.len() as u64, n);
        av(n)?;
        if self.coupe { return Err(Souci::new("câble")) }
        if self.tronque { d.pop(); }
        self.fichiers.lock().unwrap().push((dossier.map_or(nom.into(), |x| format!("{x}/{nom}")), d));
        Ok(())
    }
    fn supprimer(&self, o: &Objet) -> Res<()> { self.fichiers.lock().unwrap().retain(|f| f.0 != o.id); Ok(()) }
}

const DEPART: [(&str, usize); 5] = [("gmapbmap.img", 10), ("GMAPPROM.IMG", 20), ("D1234567A.img", 30), ("MapEssai.img", 40), ("GarminDevice.xml", 50)];

fn fausse(marque: Marque) -> Fausse { Fausse { fichiers: Arc::new(Mutex::new(DEPART.iter().map(|(n, t)| (n.to_string(), vec![7; *t])).collect())), marque, libre: 1 << 30, coupe: false, tronque: false } }
fn relier(f: &Fausse, d: &std::path::Path) -> Appareils { let f = f.clone(); Appareils::new(Some(d.join("aucun-disque")), Box::new(move || Ok(Some(Box::new(f.clone()) as Box<dyn Mtp>)))) }
struct Dossier(PathBuf);
impl Drop for Dossier { fn drop(&mut self) { let _ = std::fs::remove_dir_all(&self.0); } }
fn dossier(n: &str) -> Dossier { let d = std::env::temp_dir().join(format!("topo-essai-{n}-{}", std::process::id())); let _ = std::fs::remove_dir_all(&d); std::fs::create_dir_all(&d).unwrap(); Dossier(d) }
fn carte(d: &Dossier, nom: &str) -> CarteFaite { let f = d.0.join("source.img"); std::fs::write(&f, vec![3; 5000]).unwrap(); CarteFaite { fichier: f, nom: nom.into(), nom_montre: nom.into(), octets: 5000 } }
fn c(n: &str, o: u64) -> Carte { Carte { fichier: n.into(), octets: o } }

#[test]
fn quels_fichiers_sont_proteges() {
    for n in ["gmapbmap.img", "GMAPPROM.IMG", "gmapsupp.img", "gmaptz.img", "D1234567A.img", "d0000000z.IMG", ".cache.img", "a/b.img", "a\\b.img", "gmap.img:x.img",
              "x.img:gmap.img", "D12345~1.IMG", "note.txt", "carte.img.partiel", ".img", "a\n.img", "x*.img"] { assert!(!modifiable(n), "{n} devrait être protégé") }
    for n in ["TM_Corse.img", "MapRando.img", "D1234567.img", "D12345678.img", "Été ~ 2.img", "Pyrenees~essai.img"] { assert!(modifiable(n), "{n} devrait être libre") }
}

#[test]
fn cycle_complet_en_mtp() {
    let (d, f) = (dossier("mtp"), fausse(Marque::Garmin));
    let (m, non) = (relier(&f, &d.0), AtomicBool::new(false));
    let e = m.etat().unwrap().unwrap();
    assert_eq!((e.genre, e.affiche_des_cartes, e.cartes.len()), ("montre", true, 4));
    for (n, o) in DEPART.iter().filter(|x| x.0 != "MapEssai.img") {
        assert!(m.supprimer(&c(n, *o as u64)).is_err());
        assert!(m.recuperer(&c(n, *o as u64), &d.0.join("vol.img"), &non, &|_| {}).is_err());
        assert!(m.envoyer(&carte(&d, n), &non, &|_| {}).is_err());
    }
    let t = carte(&d, "TM_Essai.img");
    m.envoyer(&t, &non, &|_| {}).unwrap();
    assert_eq!(m.envoyer(&t, &non, &|_| {}), Err(texte("existe")));
    assert_eq!(m.envoyer(&CarteFaite { nom_montre: "tm_ESSAI.img".into(), ..t.clone() }, &non, &|_| {}), Err(texte("existe")));
    assert_eq!(m.envoyer(&carte(&d, "mapessai.IMG"), &non, &|_| {}), Err(texte("existe")));
    m.recuperer(&c("TM_Essai.img", 5000), &d.0.join("copie.img"), &non, &|_| {}).unwrap();
    assert_eq!(std::fs::read(d.0.join("copie.img")).unwrap(), vec![3; 5000]);
    assert_eq!(m.supprimer(&c("TM_Essai.img", 4999)), Err(texte("introuvable")));
    m.supprimer(&c("TM_Essai.img", 5000)).unwrap();
    assert_eq!(f.fichiers.lock().unwrap().iter().map(|x| (x.0.as_str(), x.1.len())).collect::<Vec<_>>(), DEPART);
}

#[test]
fn cable_debranche_et_place() {
    let (d, mut f, non) = (dossier("cable"), fausse(Marque::Garmin), AtomicBool::new(false));
    f.coupe = true;
    let m = relier(&f, &d.0);
    assert_eq!(m.envoyer(&carte(&d, "TM_A.img"), &non, &|_| {}), Err(texte("envoi")));
    std::fs::write(d.0.join("ancienne.img"), "gardée").unwrap();
    assert_eq!(m.recuperer(&c("MapEssai.img", 40), &d.0.join("ancienne.img"), &non, &|_| {}), Err(texte("lecture")));
    assert_eq!(std::fs::read(d.0.join("ancienne.img")).unwrap(), "gardée".as_bytes());
    assert!(!d.0.join("ancienne.img.partiel").exists());
    f.coupe = false; f.tronque = true;
    assert_eq!(relier(&f, &d.0).envoyer(&carte(&d, "TM_B.img"), &non, &|_| {}), Err(texte("verification")));
    f.libre = 1000;
    assert_eq!(relier(&f, &d.0).envoyer(&carte(&d, "TM_C.img"), &non, &|_| {}), Err(texte("place")));
    let oui = AtomicBool::new(true);
    f.libre = 1 << 30;
    assert_eq!(relier(&f, &d.0).envoyer(&carte(&d, "TM_D.img"), &oui, &|_| {}), Err(Souci::Annule));
}

#[test]
fn polar_ne_melange_pas() {
    let (d, f, non) = (dossier("polar"), fausse(Marque::Polar), AtomicBool::new(false));
    let m = relier(&f, &d.0);
    assert_eq!(m.envoyer(&carte(&d, "TM_A.img"), &non, &|_| {}), Err(texte("modele")));
    assert_eq!(m.supprimer(&c("MapEssai.img", 40)), Err(texte("modele")));
    let p = d.0.join("carte.polar");
    std::fs::write(&p, "x").unwrap();
    m.envoyer_polar(&p, &non, &|_| {}).unwrap();
    assert_eq!(m.envoyer_polar(&p, &non, &|_| {}), Err(texte("existe")));
    assert_eq!(relier(&fausse(Marque::Garmin), &d.0).envoyer_polar(&p, &non, &|_| {}), Err(texte("modele")));
}

#[test]
fn faux_disque() {
    let (d, non) = (dossier("disque"), AtomicBool::new(false));
    let g = d.0.join("volumes/EDGE/Garmin");
    std::fs::create_dir_all(&g).unwrap();
    for (n, t) in DEPART { std::fs::write(g.join(n), vec![7; t]).unwrap() }
    std::fs::write(g.join("GarminDevice.xml"), "<Device><Model><Description>Edge 1040</Description></Model></Device>").unwrap();
    let m = Appareils::new(Some(d.0.join("volumes")), Box::new(|| panic!("le disque passe avant la liaison MTP")));
    let e = m.etat().unwrap().unwrap();
    assert_eq!((e.modele.as_str(), e.genre, e.cartes.len()), ("Edge 1040", "edge", 4));
    for (n, o) in &DEPART[..3] {
        assert!(m.supprimer(&c(n, *o as u64)).is_err());
        assert!(m.envoyer(&carte(&d, n), &non, &|_| {}).is_err());
    }
    let t = carte(&d, "TM_Essai.img");
    m.envoyer(&t, &non, &|_| {}).unwrap();
    assert_eq!(m.envoyer(&t, &non, &|_| {}), Err(texte("existe")));
    assert_eq!(m.envoyer(&carte(&d, "MapEssai.img"), &non, &|_| {}), Err(texte("existe")));
    assert_eq!(std::fs::read(g.join("MapEssai.img")).unwrap(), vec![7; 40]);
    // Enregistrer sur l'appareil lui-même pourrait y remplacer un fond.
    assert!(m.recuperer(&c("TM_Essai.img", 5000), &g.join("gmapbmap.img"), &non, &|_| {}).is_err());
    assert_eq!(std::fs::read(g.join("gmapbmap.img")).unwrap(), vec![7; 10]);
    m.recuperer(&c("TM_Essai.img", 5000), &d.0.join("copie.img"), &non, &|_| {}).unwrap();
    let stop = AtomicBool::new(false);
    assert_eq!(m.envoyer(&carte(&d, "TM_Stop.img"), &stop, &|_| stop.store(true, Ordering::Relaxed)), Ok(())); // un seul bloc : déjà fini
    stop.store(true, Ordering::Relaxed);
    assert_eq!(m.envoyer(&carte(&d, "TM_Stop2.img"), &stop, &|_| {}), Err(Souci::Annule));
    assert!(!g.join("TM_Stop2.img").exists());
    for n in ["TM_Essai.img", "TM_Stop.img", "MapEssai.img"] { m.supprimer(&c(n, std::fs::metadata(g.join(n)).unwrap().len())).unwrap() }
    let mut l: Vec<_> = std::fs::read_dir(&g).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
    l.sort();
    assert_eq!(l, ["D1234567A.img", "GMAPPROM.IMG", "GarminDevice.xml", "gmapbmap.img"]);
}

fn parcours(nom: &str) -> Vec<u8> { fit::ecrire(&Trace { nom: nom.into(), points: (0..50).map(|i| Point { lat: 42.8 + i as f64 * 1e-3, lon: 2.5, ele: Some(300.0 + i as f64) }).collect() }, Activite::Vtt, Activite::Vtt.allure()) }

/// Les mêmes gestes en MTP et sur disque. `ecrire` change un fichier sur l'appareil, dans le dos de l'application.
fn cycle_des_traces(m: &Appareils, ecrire: &dyn Fn(&str, Option<Vec<u8>>), lire: &dyn Fn(&str) -> Option<Vec<u8>>) {
    let non = AtomicBool::new(false);
    let mut seance = parcours("Séance");
    let i = seance.len(); seance[14 + 6 + 15 + 1] = 4; let c = fit::crc(&seance[..i - 2]); seance[i - 2..].copy_from_slice(&c.to_le_bytes());
    assert_eq!(fit::genre(&seance), Some(4));
    ecrire("Courses/lac.fit", Some(parcours("Tour du lac")));
    ecrire("Courses/casse.fit", Some(vec![1; 30]));
    ecrire("NewFiles/seance.fit", Some(seance));
    ecrire("NewFiles/reglage.fit", Some(vec![2; 30]));
    ecrire("Courses/notes.txt", Some(vec![3; 30]));
    let ids = || m.traces(&|_| {}).unwrap().iter().map(|t| (t.id(), t.nom().to_string())).collect::<Vec<_>>();
    let s = |l: &[(&str, &str)]| l.iter().map(|x| (x.0.to_string(), x.1.to_string())).collect::<Vec<_>>();
    assert_eq!(ids(), s(&[("Courses/casse.fit", "casse"), ("Courses/lac.fit", "Tour du lac")]));
    let neuf = parcours("Crête");
    m.envoyer_trace(&neuf, "Crete.fit", &non, &|_| {}).unwrap();
    assert_eq!(lire("NewFiles/Crete.fit").as_ref(), Some(&neuf));
    assert_eq!(m.envoyer_trace(&parcours("autre"), "CRETE.fit", &non, &|_| {}), Err(texte("existe-trace")));
    assert_eq!(lire("NewFiles/Crete.fit"), Some(neuf));
    for n in ["../x.fit", "a:b.fit", "x.img", ".fit", ".x.fit", "ABCDEF~1.FIT"] { assert_eq!(m.envoyer_trace(&parcours("x"), n, &non, &|_| {}), Err(texte("nom-trace")), "{n}") }
    assert!(m.envoyer_trace(b"bonjour", "x.fit", &non, &|_| {}).is_err());
    let l = m.traces(&|_| {}).unwrap();
    assert_eq!(l.len(), 3);
    let lac = l.iter().find(|t| t.fichier == "lac.fit").unwrap();
    // Même nom, même taille, autre contenu : on ne supprime pas.
    let (vrai, mut autre) = (lire("Courses/lac.fit").unwrap(), lire("Courses/lac.fit").unwrap());
    *autre.last_mut().unwrap() ^= 1;
    ecrire("Courses/lac.fit", Some(autre));
    assert_eq!(m.supprimer_trace(lac), Err(texte("change")));
    ecrire("Courses/lac.fit", Some(vrai));
    for x in [TraceMontre { contenu: None, ..lac.clone() }, TraceMontre { fichier: "../lac.fit".into(), ..lac.clone() }, TraceMontre { dossier: "Activity", ..lac.clone() }] { assert_eq!(m.supprimer_trace(&x), Err(texte("nom-trace"))) }
    m.supprimer_trace(lac).unwrap();
    assert_eq!(m.supprimer_trace(lac), Err(texte("change")));
    m.supprimer_trace(l.iter().find(|t| t.fichier == "Crete.fit").unwrap()).unwrap();
    assert_eq!(ids(), s(&[("Courses/casse.fit", "casse")]));
    for n in ["NewFiles/seance.fit", "NewFiles/reglage.fit", "Courses/notes.txt"] { assert!(lire(n).is_some(), "{n} a disparu") }
}

#[test]
fn traces_en_mtp() {
    let (d, f) = (dossier("traces-mtp"), fausse(Marque::Garmin));
    let m = relier(&f, &d.0);
    assert_eq!(m.traces(&|_| {}), Ok(vec![]));
    assert_eq!(m.envoyer_trace(&parcours("x"), "x.fit", &AtomicBool::new(false), &|_| {}), Err(texte("parcours")));
    let ecrire = |n: &str, c: Option<Vec<u8>>| { let mut l = f.fichiers.lock().unwrap(); l.retain(|x| x.0 != n); if let Some(c) = c { l.push((n.into(), c)) } };
    cycle_des_traces(&m, &ecrire, &|n| f.fichiers.lock().unwrap().iter().find(|x| x.0 == n).map(|x| x.1.clone()));
    // Câble débranché pendant la lecture : listé, mais pas supprimable.
    ecrire("Courses/lac.fit", Some(parcours("Tour du lac")));
    let m = relier(&Fausse { coupe: true, ..f.clone() }, &d.0);
    let t = m.traces(&|_| {}).unwrap().into_iter().find(|t| t.fichier == "lac.fit").unwrap();
    assert_eq!((t.nom(), m.supprimer_trace(&t)), ("lac", Err(texte("nom-trace"))));
    let p = relier(&fausse(Marque::Polar), &d.0);
    assert_eq!((p.traces(&|_| {}), p.envoyer_trace(&parcours("x"), "x.fit", &AtomicBool::new(false), &|_| {})), (Err(texte("modele")), Err(texte("modele"))));
}

#[test]
fn traces_sur_disque() {
    let d = dossier("traces-disque");
    let g = d.0.join("volumes/EDGE/Garmin");
    std::fs::create_dir_all(&g).unwrap();
    std::fs::write(g.join("GarminDevice.xml"), "<Description>Edge 1040</Description>").unwrap();
    let m = Appareils::new(Some(d.0.join("volumes")), Box::new(|| panic!("le disque passe avant la liaison MTP")));
    assert_eq!(m.envoyer_trace(&parcours("x"), "x.fit", &AtomicBool::new(false), &|_| {}), Err(texte("parcours")));
    for n in DOSSIERS_TRACES { std::fs::create_dir_all(g.join(n)).unwrap() }
    cycle_des_traces(&m, &|n, c| match c { Some(c) => std::fs::write(g.join(n), c).unwrap(), None => std::fs::remove_file(g.join(n)).unwrap() }, &|n| std::fs::read(g.join(n)).ok());
}
