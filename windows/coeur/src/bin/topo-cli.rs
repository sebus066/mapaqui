//! Outil d'essai, équivalent de `topo-cli` sur Mac.
//!   topo-cli zone <ressources> <travail> <nom> <ouest,sud,est,nord> <thème>
//!   topo-cli region <ressources> <travail> <région> <thème> <équidistance> <bâtiments 0/1>
//!   topo-cli styles <ressources> <sortie>         tous les thèmes et plusieurs choix d'éléments, pour comparer
//!   topo-cli appareil [dossier des volumes]       lit l'appareil branché, sans rien modifier
//!   topo-cli volume <dossier des volumes> <carte> essai complet sur un FAUX appareil
//!   topo-cli wpd <carte>                          pareil en MTP ; refusé sans l'option de compilation « essai-wpd »
//!   topo-cli lire <gpx ou fit>…                   ouvre des tracés
//!   topo-cli trace <pied|route|vtt> <sortie sans extension> <lat,lon> <lat,lon>…   tracé sur les chemins
//! TOPO_ELEMENTS=sentiers,eau : éléments affichés ; « -eau » : tout sauf l'eau.
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::sync::Mutex;
use std::time::Instant;
use topo_coeur::{appareil::*, chemins, fit, trace::*, fabrique, grande::*, options::*, theme, zone::Zone, CarteFaite, Etape, Suivi};

fn elements(o: &mut Options, v: &str) {
    o.affiches = if v == "tout" { Options::tout() } else if let Some(x) = v.strip_prefix('-') {
        let mut t = Options::tout();
        t.remove(&Element::depuis(x).expect("élément inconnu"));
        t
    } else { v.split(',').map(|x| Element::depuis(x).expect("élément inconnu")).collect() };
}

fn main() {
    topo_coeur::outils::lier_les_enfants();
    let a: Vec<String> = std::env::args().collect();
    let r: Vec<&str> = a.iter().map(String::as_str).collect();
    if let Err(e) = executer(&r[1..]) { println!("ERREUR {e}"); std::process::exit(1) }
}

fn executer(a: &[&str]) -> topo_coeur::Res<()> {
    let absolu = |p: &str| std::path::absolute(p).unwrap();
    let (annule, t0, avant) = (AtomicBool::new(false), Instant::now(), Mutex::new((String::new(), -1)));
    let av = |e: Etape, p: f64| {
        let mut v = avant.lock().unwrap();
        let k = (p * 20.0) as i32;
        if v.0 != e.titre() || k > v.1 { *v = (e.titre().into(), k); println!("{:7.1} s  {} {:3.0} %", t0.elapsed().as_secs_f64(), e.titre(), p * 100.0) }
    };
    let s = Suivi { annule: &annule, av: &av };
    let mut o = Options::default();
    let trouver = |t: &str| theme::THEMES.iter().find(|x| x.id == t).expect("thème inconnu");
    match a {
        ["zone", res, travail, nom, z, t] => {
            let c: Vec<f64> = z.split(',').map(|x| x.parse().expect("zone invalide")).collect();
            if let Ok(v) = std::env::var("TOPO_ELEMENTS") { elements(&mut o, &v) }
            let c = fabrique::creer(&absolu(res), &absolu(travail), nom, &Zone::new(c[0], c[1], c[2], c[3]), trouver(t), &o, &s)?;
            println!("OK {} {} octets en {} s", c.fichier.display(), c.octets, t0.elapsed().as_secs());
        }
        ["region", res, travail, id, t, pas, bat] => {
            let (res, travail) = (absolu(res), absolu(travail));
            let l = Region::toutes(&res);
            let r = l.iter().find(|r| r.id == *id).expect("région inconnue");
            o.equidistance = pas.parse().unwrap_or(20);
            if *bat != "1" { o.affiches.remove(&Element::Batiments); }
            if let Ok(v) = std::env::var("TOPO_ELEMENTS") { elements(&mut o, &v) }
            let c = GrandeCarte { ressources: &res, travail: &travail }.creer(&r.nom, r, trouver(t), &o, &s)?;
            println!("OK {} {} octets en {} s", c.fichier.display(), c.octets, t0.elapsed().as_secs());
        }
        ["styles", res, sortie] => {
            for t in &theme::THEMES { for v in ["defaut", "tout", "sommets", "-balises", "-nature"] {
                let mut o = Options::default();
                if v != "defaut" { elements(&mut o, v) }
                let d = Path::new(sortie).join(format!("{}{v}", t.id));
                std::fs::create_dir_all(&d)?;
                theme::ecrire(t, &o, &Path::new(res).join("style"), &d, 8323)?;
            } }
            println!("OK");
        }
        ["appareil", v @ ..] => println!("{:#?}", Appareils::new(v.first().map(PathBuf::from), mtp_du_systeme()).etat()?),
        ["volume", v, carte] => essai(&Appareils::new(Some(PathBuf::from(v)), Box::new(|| Ok(None))), Path::new(carte), &Path::new(v).with_extension("copies"))?,
        ["wpd", carte] if cfg!(feature = "essai-wpd") => essai(&Appareils::new(Some(PathBuf::from("Z:\\rien")), mtp_du_systeme()), Path::new(carte), &std::env::temp_dir().join("topo-copies"))?,
        ["lire", l @ ..] => for f in l {
            match Trace::lire(Path::new(f)) {
                Ok((t, n)) => println!("{f} «{}» {} points {} m {:?} autres : {n}", t.nom, t.points.len(), t.distance() as i64, t.points[0]),
                Err(e) => println!("{f} refusé : {e}"),
            }
        },
        ["trace", act, sortie, etapes @ ..] => {
            let act = match *act { "route" => Activite::Route, "vtt" => Activite::Vtt, _ => Activite::Pied };
            let e: Vec<Point> = etapes.iter().map(|x| { let (a, o) = x.split_once(',').expect("lat,lon"); Point::new(a.parse().unwrap(), o.parse().unwrap()) }).collect();
            let (c, mut p) = (chemins::Chemins::default(), Vec::new());
            for w in e.windows(2) {
                let r = c.relier(w[0], w[1], act, &[], &annule)?.ok_or_else(|| topo_coeur::Souci::new("aucun chemin"))?;
                println!("{:.1} s  {} points", t0.elapsed().as_secs_f64(), r.len());
                p.extend(r);
            }
            let t = Trace { nom: "Tour d'essai é&<".into(), points: chemins::altitudes(&chemins::affiner(&p), None, &annule)? };
            std::fs::write(format!("{sortie}.gpx"), t.gpx())?;
            std::fs::write(format!("{sortie}.fit"), fit::ecrire(&t, act, act.allure()))?;
            println!("OK {} m {:?} {} s", t.distance() as i64, t.denivele(), t.temps(act.allure()).last().unwrap_or(&0.0));
            for x in ["gpx", "fit"] { let l = Trace::lire(Path::new(&format!("{sortie}.{x}")))?.0; println!("{x} {} {} {} {:?}", l.nom, l.points.len(), l.distance() as i64, l.denivele()) }
        }
        ["boucle", act, km, cap, depart, sortie, cache] => { // boucle automatique, avec le cache des chemins dans `cache`
            let act = match *act { "route" => Activite::Route, "vtt" => Activite::Vtt, _ => Activite::Pied };
            let (a, o) = depart.split_once(',').expect("lat,lon");
            let c = chemins::Chemins::avec_cache(Path::new(cache));
            let (e, t) = c.boucle(Point::new(a.parse().unwrap(), o.parse().unwrap()), km.parse::<f64>().unwrap() * 1000.0, cap.parse().unwrap(), act, &annule)?.ok_or_else(|| topo_coeur::Souci::new("aucune boucle"))?;
            let t = Trace { nom: "Boucle".into(), points: chemins::altitudes(&chemins::assembler(&t), None, &annule)? };
            std::fs::write(format!("{sortie}.gpx"), t.gpx())?;
            println!("OK {} m, {} étapes, {:.0} s", t.distance() as i64, e.len(), t0.elapsed().as_secs_f64());
        }
        _ => { println!("Voir l'en-tête de topo-cli.rs"); std::process::exit(2) }
    }
    Ok(())
}

/// Déroule tout le cycle et s'arrête à la première protection qui ne joue pas.
fn essai(m: &Appareils, carte: &Path, copies: &Path) -> topo_coeur::Res<()> {
    let (non, rien) = (AtomicBool::new(false), |_: f64| {});
    std::fs::create_dir_all(copies)?;
    let etat = || m.etat().map(|e| e.expect("aucun appareil"));
    let noms = || etat().map(|e| { let mut n: Vec<_> = e.cartes.iter().map(|c| (c.fichier.clone(), c.octets)).collect(); n.sort(); n });
    let e = etat()?;
    println!("{} ({}), {} libres sur {}", e.modele, e.genre, e.libre, e.capacite);
    let depart = noms()?;
    println!("départ : {depart:?}");
    let c = CarteFaite { fichier: carte.into(), nom: "essai".into(), nom_montre: "TM_Essai.img".into(), octets: std::fs::metadata(carte)?.len() };
    let suivi = Mutex::new(Vec::new());
    m.envoyer(&c, &non, &|p| suivi.lock().unwrap().push(p))?;
    assert!(noms()?.contains(&(c.nom_montre.clone(), c.octets)));
    println!("envoyée, {} points d'avancement", suivi.lock().unwrap().len());
    println!("2e envoi refusé : {}", m.envoyer(&c, &non, &rien).expect_err("DANGER : remplacée"));
    let bis = CarteFaite { nom_montre: "tm_essai.IMG".into(), ..c.clone() };
    println!("autre casse refusée : {}", m.envoyer(&bis, &non, &rien).expect_err("DANGER : remplacée"));
    for n in ["gmapsupp.img", "D7654321Z.img", "notes.txt", "a/b.img"] {
        println!("envoi de {n} refusé : {}", m.envoyer(&CarteFaite { nom_montre: n.into(), ..c.clone() }, &non, &rien).expect_err("DANGER"));
    }
    let t = Carte { fichier: c.nom_montre.clone(), octets: c.octets };
    let copie = copies.join("copie.img");
    m.recuperer(&t, &copie, &non, &rien)?;
    assert_eq!(std::fs::read(&copie)?, std::fs::read(carte)?, "la copie diffère");
    println!("sauvegardée à l'identique");
    println!("taille différente : {}", m.supprimer(&Carte { octets: t.octets + 1, ..t.clone() }).expect_err("DANGER"));
    for x in etat()?.cartes.iter().filter(|x| !modifiable(&x.fichier)) {
        println!("{} protégé : {}", x.fichier, m.supprimer(x).expect_err("DANGER : fond supprimé"));
        m.recuperer(x, &copies.join("fond.img"), &non, &rien).expect_err("DANGER : fond copié");
    }
    for n in ["gmapbmap.img", "GMAPPROM.IMG", "D1234567A.img", "../secret.img", "GarminDevice.xml", "gmapbmap.img:x.img", "D12345~1.IMG"] {
        m.supprimer(&Carte { fichier: n.into(), octets: 2 }).expect_err("DANGER");
    }
    m.supprimer(&t)?;
    println!("supprimée ; 2e fois : {}", m.supprimer(&t).expect_err("déjà supprimée"));
    // Parcours
    let f = |nom: &str| fit::ecrire(&Trace { nom: nom.into(), points: (0..3000).map(|i| Point { lat: 42.8 + i as f64 * 1e-4, lon: 2.5, ele: Some(300.0) }).collect() }, Activite::Pied, Activite::Pied.allure());
    let avant = m.traces(&rien)?;
    println!("parcours : {:?}", avant.iter().map(|t| (t.id(), t.nom().to_string())).collect::<Vec<_>>());
    m.envoyer_trace(&f("Crête d'été"), "Crete_essai.fit", &non, &rien)?;
    println!("2e envoi du parcours refusé : {}", m.envoyer_trace(&f("autre"), "crete_ESSAI.fit", &non, &rien).expect_err("DANGER : remplacé"));
    let l = m.traces(&rien)?;
    let t = l.iter().find(|t| t.fichier == "Crete_essai.fit").expect("parcours absent de la liste");
    assert_eq!((t.nom(), t.dossier, t.contenu.as_ref()), ("Crête d'été", "NewFiles", Some(&f("Crête d'été"))));
    let mut faux = t.clone();
    if let Some(c) = &mut faux.contenu { c[100] ^= 1 }
    println!("contenu différent : {}", m.supprimer_trace(&faux).expect_err("DANGER"));
    m.supprimer_trace(t)?;
    println!("parcours supprimé ; 2e fois : {}", m.supprimer_trace(t).expect_err("déjà supprimé"));
    assert_eq!(m.traces(&rien)?, avant);
    // Arrêt en cours d'envoi : rien ne doit rester.
    let stop = AtomicBool::new(false);
    let gros = copies.join("gros.img"); // plusieurs blocs, pour s'arrêter vraiment au milieu
    std::fs::write(&gros, vec![5u8; 12 << 20])?;
    let g = CarteFaite { fichier: gros, nom_montre: "TM_Arret.img".into(), octets: 12 << 20, ..c.clone() };
    assert_eq!(m.envoyer(&g, &stop, &|_| stop.store(true, std::sync::atomic::Ordering::Relaxed)), Err(topo_coeur::Souci::Annule));
    println!("envoi arrêté au milieu");
    std::fs::remove_dir_all(copies)?;
    assert_eq!(noms()?, depart, "l'appareil n'est pas revenu à son état de départ");
    println!("OK : appareil revenu à son état de départ");
    Ok(())
}
