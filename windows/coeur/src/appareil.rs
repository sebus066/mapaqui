//! Cartes de l'appareil : lire, envoyer, sauvegarder, supprimer.
//!
//! Deux liaisons, comme sur Mac : les appareils montés comme un disque (Edge, GPS) et les autres, en MTP (montres).
//! Toutes les protections sont ici, au-dessus des deux liaisons :
//! - seules les cartes « .img » ajoutées peuvent être touchées, jamais les fonds livrés par Garmin ;
//! - un fichier déjà présent n'est jamais remplacé ;
//! - la taille attendue confirme qu'il s'agit bien du fichier montré à l'utilisateur.
use crate::{fit, trace::Trace, outils, CarteFaite, Res, Souci};
use serde::{Deserialize, Serialize};
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::sync::Mutex;

/// Fonds livrés par Garmin : gmap*.img et D1234567A.img.
pub fn de_garmin(fichier: &str) -> bool {
    let n = fichier.to_lowercase();
    let o = n.as_bytes();
    n.starts_with("gmap") || (o.len() == 13 && o[0] == b'd' && o[1..8].iter().all(u8::is_ascii_digit) && o[8].is_ascii_lowercase() && n.ends_with(".img"))
}
/// Carte ajoutée après coup : elle peut être sauvegardée et supprimée. Les fonds de Garmin, jamais.
pub fn modifiable(fichier: &str) -> bool {
    // « : » ouvrirait un flux caché d'un autre fichier sous Windows ; « ~ » peut désigner un autre fichier par son nom court.
    nom_simple(fichier, ".img") && !de_garmin(fichier)
}
fn nom_simple(f: &str, fin: &str) -> bool {
    f.to_lowercase().ends_with(fin) && f.len() > 4 && !f.starts_with('.') && !f.chars().any(|c| c.is_control() || "/\\:*?\"<>|".contains(c)) && !nom_court(f)
}
/// Parcours : un fichier « .fit », dans l'un de ces deux dossiers seulement.
pub fn est_trace(fichier: &str) -> bool { nom_simple(fichier, ".fit") }
/// « Courses » : rangés par l'appareil ; « NewFiles » : déposés, l'appareil les range quand on le débranche.
pub const DOSSIERS_TRACES: [&str; 2] = ["Courses", "NewFiles"];

/// Parcours présent sur l'appareil, avec son contenu tel qu'il a été montré à l'utilisateur.
#[derive(Debug, Clone, PartialEq)]
pub struct TraceMontre {
    pub dossier: &'static str,
    pub fichier: String,
    pub octets: u64,
    /// `None` si l'appareil n'a pas laissé lire le fichier. Il ne peut alors pas être supprimé : impossible de vérifier que c'est le même.
    pub contenu: Option<Vec<u8>>,
    pub trace: Option<Trace>,
}
impl TraceMontre {
    /// `None` pour une séance, des réglages, ou un fichier de « NewFiles » qu'on ne sait pas lire.
    fn new(dossier: &'static str, fichier: String, octets: u64, contenu: Option<Vec<u8>>) -> Option<TraceMontre> {
        let genre = contenu.as_deref().and_then(fit::genre);
        if genre != Some(6) && (dossier == "NewFiles" || genre.is_some()) { return None }
        let trace = contenu.as_deref().filter(|d| fit::est_fit(d)).and_then(|d| fit::lire(d, &fichier[..fichier.len() - 4]).ok());
        Some(TraceMontre { dossier, fichier, octets, contenu, trace })
    }
    pub fn id(&self) -> String { format!("{}/{}", self.dossier, self.fichier) }
    pub fn nom(&self) -> &str { self.trace.as_ref().map_or(&self.fichier[..self.fichier.len() - 4], |t| &t.nom) }
}
impl Serialize for TraceMontre {
    fn serialize<S: serde::Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        use serde::ser::SerializeStruct;
        let mut x = s.serialize_struct("TraceMontre", 8)?;
        x.serialize_field("id", &self.id())?;
        x.serialize_field("fichier", &self.fichier)?;
        x.serialize_field("nom", self.nom())?;
        x.serialize_field("distance", &self.trace.as_ref().map(Trace::distance))?;
        x.serialize_field("montee", &self.trace.as_ref().and_then(Trace::denivele).map(|d| d.0))?;
        x.serialize_field("enAttente", &(self.dossier == "NewFiles"))?;
        x.serialize_field("lisible", &self.trace.is_some())?;
        x.serialize_field("supprimable", &self.contenu.is_some())?;
        x.end()
    }
}
/// « D12345~1.IMG » : nom court que Windows donne à un autre fichier.
fn nom_court(f: &str) -> bool {
    let b = &f[..f.len() - 4];
    b.len() <= 8 && b.rsplit_once('~').is_some_and(|(_, n)| !n.is_empty() && n.bytes().all(|o| o.is_ascii_digit()))
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct Carte { pub fichier: String, pub octets: u64 }
impl Carte {
    pub fn creee_ici(&self) -> bool { self.fichier.starts_with("TM_") }
    pub fn titre(&self) -> String {
        let n = self.fichier.rsplit_once('.').map_or(&self.fichier[..], |x| x.0);
        n.strip_prefix("TM_").unwrap_or(n).replace('_', " ")
    }
}
impl Serialize for Carte {
    fn serialize<S: serde::Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        use serde::ser::SerializeStruct;
        let mut x = s.serialize_struct("Carte", 6)?;
        x.serialize_field("fichier", &self.fichier)?;
        x.serialize_field("octets", &self.octets)?;
        x.serialize_field("titre", &self.titre())?;
        x.serialize_field("creeeIci", &self.creee_ici())?;
        x.serialize_field("deGarmin", &de_garmin(&self.fichier))?;
        x.serialize_field("modifiable", &modifiable(&self.fichier))?;
        x.end()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Marque { Garmin, Polar }

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Etat {
    pub marque: Marque,
    pub modele: String,
    /// « montre », « edge » ou « gps ».
    pub genre: &'static str,
    pub capacite: u64,
    pub libre: u64,
    pub cartes: Vec<Carte>,
    /// Garmin livre un fond « gmap… » sur tous ses modèles à cartes.
    pub affiche_des_cartes: bool,
    #[serde(skip)]
    pub dossier: Option<PathBuf>,
}
impl Etat {
    fn new(marque: Marque, modele: String, capacite: u64, libre: u64, cartes: Vec<Carte>, dossier: Option<PathBuf>) -> Etat {
        let m = modele.to_lowercase();
        const GPS: [&str; 11] = ["gpsmap", "etrex", "oregon", "montana", "dakota", "colorado", "inreach", "alpha", "astro", "rino", "monterra"];
        Etat {
            genre: if m.contains("edge") { "edge" } else if GPS.iter().any(|g| m.contains(g)) { "gps" } else { "montre" },
            affiche_des_cartes: marque == Marque::Polar || cartes.iter().any(|c| c.fichier.to_lowercase().starts_with("gmap")),
            marque, modele, capacite, libre, cartes, dossier,
        }
    }
}

/// Avancement d'une copie, entre 0 et 1.
pub type Av<'a> = &'a (dyn Fn(f64) + Sync);

/// Fichier vu à travers la liaison MTP.
#[derive(Debug, Clone, PartialEq)]
pub struct Objet { pub id: String, pub nom: String, pub octets: u64 }

/// Un appareil ouvert en MTP. Ne fait que des gestes simples : les décisions sont prises plus haut.
pub trait Mtp {
    fn marque(&self) -> Marque;
    fn modele(&self) -> String;
    /// Capacité et place libre.
    fn place(&self) -> Res<(u64, u64)>;
    /// Fichiers du dossier des cartes : GARMIN, ou la racine chez Polar.
    fn lister(&self) -> Res<Vec<Objet>>;
    fn lire(&self, o: &Objet, vers: &mut dyn Write, avance: &mut dyn FnMut(u64) -> Res<()>) -> Res<()>;
    /// Fichiers d'un sous-dossier de GARMIN ; `None` si ce dossier n'existe pas.
    fn lister_dans(&self, dossier: &str) -> Res<Option<Vec<Objet>>>;
    /// Écrit dans le dossier des cartes, ou dans l'un de ses sous-dossiers.
    fn ecrire(&self, dossier: Option<&str>, nom: &str, octets: u64, de: &mut dyn Read, avance: &mut dyn FnMut(u64) -> Res<()>) -> Res<()>;
    fn supprimer(&self, o: &Objet) -> Res<()>;
}
/// Cherche un appareil MTP branché ; `None` s'il n'y en a pas.
pub type Ouvrir = Box<dyn Fn() -> Res<Option<Box<dyn Mtp>>> + Send + Sync>;

pub struct Appareils {
    /// Remplace la liste des disques, pour les essais sur un faux appareil.
    pub racines: Option<PathBuf>,
    ouvrir: Ouvrir,
    /// Un seul accès à la fois.
    occupe: Mutex<()>,
}

pub fn mtp_du_systeme() -> Ouvrir {
    #[cfg(windows)]
    { Box::new(crate::wpd::ouvrir) }
    #[cfg(not(windows))]
    { Box::new(|| Ok(None)) }
}

impl Appareils {
    pub fn new(racines: Option<PathBuf>, ouvrir: Ouvrir) -> Self { Appareils { racines, ouvrir, occupe: Mutex::new(()) } }

    /// `None` si aucun appareil n'est branché.
    pub fn etat(&self) -> Res<Option<Etat>> {
        let _seul = self.occupe.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(v) = self.disque() { return Ok(Some(v)) }
        let Some(m) = (self.ouvrir)()? else { return Ok(None) };
        let (cap, libre) = m.place()?;
        let garmin = m.marque() == Marque::Garmin;
        let cartes = m.lister()?.into_iter().filter(|o| !garmin || est_img(&o.nom)).map(|o| Carte { fichier: o.nom, octets: o.octets }).collect();
        Ok(Some(Etat::new(m.marque(), m.modele(), cap, libre, cartes, None)))
    }

    pub fn envoyer(&self, c: &CarteFaite, annule: &AtomicBool, av: Av) -> Res<()> {
        let _seul = self.occupe.lock().unwrap_or_else(|e| e.into_inner());
        if !modifiable(&c.nom_montre) { return Err(texte("nom")) }
        if let Some(v) = self.disque() { return copier_sur_disque(c, &v, annule, av) }
        self.envoyer_mtp(Marque::Garmin, &c.fichier, &c.nom_montre, annule, av)
    }

    /// Copie une carte officielle, téléchargée depuis Polar Flow, sur une montre Polar.
    pub fn envoyer_polar(&self, f: &Path, annule: &AtomicBool, av: Av) -> Res<()> {
        let _seul = self.occupe.lock().unwrap_or_else(|e| e.into_inner());
        let nom = f.file_name().and_then(|n| n.to_str()).ok_or_else(|| texte("nom"))?;
        self.envoyer_mtp(Marque::Polar, f, nom, annule, av)
    }

    fn envoyer_mtp(&self, marque: Marque, f: &Path, nom: &str, annule: &AtomicBool, av: Av) -> Res<()> {
        let m = (self.ouvrir)()?.ok_or_else(|| texte("absente"))?;
        if m.marque() != marque { return Err(texte("modele")) }
        let octets = outils::taille(f);
        if octets == 0 { return Err(Souci::new("Ce fichier est vide ou illisible.")) }
        if m.lister()?.iter().any(|o| meme_nom(&o.nom, nom)) { return Err(texte("existe")) }
        if octets + 50_000_000 > m.place()?.1 { return Err(texte("place")) }
        let r = m.ecrire(None, nom, octets, &mut fs::File::open(f)?, &mut |fait| pas(annule, av, fait, octets));
        if let Err(e) = r { return Err(if e == Souci::Annule { e } else { texte("envoi") }) }
        // Relecture : on ne déclare la réussite que si l'appareil annonce la bonne taille.
        if !m.lister()?.iter().any(|o| meme_nom(&o.nom, nom) && o.octets == octets) { return Err(texte("verification")) }
        Ok(())
    }

    pub fn supprimer(&self, c: &Carte) -> Res<()> {
        let _seul = self.occupe.lock().unwrap_or_else(|e| e.into_inner());
        if !modifiable(&c.fichier) { return Err(texte("nom")) }
        if let Some(d) = self.disque().and_then(|v| v.dossier) {
            let f = sur_disque(&d, c)?;
            return fs::remove_file(f).map_err(|_| texte("suppression"));
        }
        let m = self.garmin_mtp()?;
        let o = sur_mtp(&*m, c)?;
        m.supprimer(&o).map_err(|_| texte("suppression"))?;
        if m.lister()?.iter().any(|x| x.id == o.id && x.nom == o.nom) { return Err(texte("suppression")) }
        Ok(())
    }

    /// Copie une carte de l'appareil vers le PC. Le fichier n'apparaît que s'il est complet.
    pub fn recuperer(&self, c: &Carte, fin: &Path, annule: &AtomicBool, av: Av) -> Res<()> {
        let _seul = self.occupe.lock().unwrap_or_else(|e| e.into_inner());
        if !modifiable(&c.fichier) { return Err(texte("nom")) }
        let parent = fin.parent().filter(|p| p.is_dir()).ok_or_else(|| Souci::new("Ce dossier n'existe pas sur le PC."))?;
        let disque = self.disque().and_then(|v| v.dossier);
        // Enregistrer sur l'appareil lui-même pourrait y remplacer un fichier.
        if let Some(d) = &disque {
            let r = |p: &Path| p.canonicalize().ok();
            if r(parent).zip(d.parent().and_then(r)).is_some_and(|(p, a)| p.starts_with(a)) { return Err(Souci::new("Choisis un dossier du PC, pas l'appareil lui-même.")) }
        }
        if outils::libre(parent) <= c.octets + 500_000_000 { return Err(Souci::new("Il n'y a pas assez de place sur le PC pour cette carte.")) }
        let mut n = fin.as_os_str().to_owned();
        n.push(".partiel");
        let partiel = Effacer(PathBuf::from(n));
        let mut s = fs::File::create(&partiel.0)?;
        let mut avance = |fait| pas(annule, av, fait, c.octets);
        let r = match disque {
            Some(d) => fs::File::open(sur_disque(&d, c)?).map_err(Souci::from).and_then(|mut e| transvaser(&mut e, &mut s, &mut avance)),
            None => { let m = self.garmin_mtp()?; let o = sur_mtp(&*m, c)?; m.lire(&o, &mut s, &mut avance) }
        };
        if let Err(e) = r { return Err(if e == Souci::Annule { e } else { texte("lecture") }) }
        s.sync_all()?;
        drop(s);
        if outils::taille(&partiel.0) != c.octets { return Err(texte("lecture")) }
        Ok(fs::rename(&partiel.0, fin)?)
    }

    // Parcours

    /// Parcours de l'appareil, lus un par un pour connaître leur vrai nom et leur distance.
    pub fn traces(&self, av: Av) -> Res<Vec<TraceMontre>> {
        const MAX: u64 = 20_000_000;
        let _seul = self.occupe.lock().unwrap_or_else(|e| e.into_inner());
        let mut l = Vec::new();
        if let Some(d) = self.disque().and_then(|v| v.dossier) {
            for n in DOSSIERS_TRACES {
                for e in fs::read_dir(d.join(n)).into_iter().flatten().flatten().filter(|e| e.file_type().is_ok_and(|t| t.is_file())) {
                    let (Ok(f), Ok(o)) = (e.file_name().into_string(), e.metadata().map(|m| m.len())) else { continue };
                    if est_trace(&f) && o <= MAX { l.extend(TraceMontre::new(n, f, o, fs::read(e.path()).ok())) }
                }
            }
        } else {
            let m = self.garmin_mtp()?;
            let mut tous = Vec::new();
            for n in DOSSIERS_TRACES { tous.extend(m.lister_dans(n)?.unwrap_or_default().into_iter().filter(|o| est_trace(&o.nom) && o.octets <= MAX).map(|o| (n, o))) }
            for (i, (n, o)) in tous.iter().enumerate() {
                l.extend(TraceMontre::new(n, o.nom.clone(), o.octets, lire_trace(&*m, o)));
                av((i + 1) as f64 / tous.len() as f64);
            }
        }
        l.sort_by_cached_key(|t| (outils::sans_accents(t.nom()).to_lowercase(), t.id()));
        Ok(l)
    }

    /// Dépose un parcours FIT. L'appareil le range dans ses parcours quand on le débranche.
    pub fn envoyer_trace(&self, fit: &[u8], nom: &str, annule: &AtomicBool, av: Av) -> Res<()> {
        let _seul = self.occupe.lock().unwrap_or_else(|e| e.into_inner());
        if !est_trace(nom) || fit::genre(fit) != Some(6) { return Err(texte("nom-trace")) }
        let octets = fit.len() as u64;
        if let Some(v) = self.disque() {
            let d = v.dossier.ok_or_else(|| texte("absente"))?.join("NewFiles");
            if !d.is_dir() { return Err(texte("parcours")) }
            if octets + 2_000_000 >= v.libre { return Err(texte("place")) }
            let f = d.join(nom);
            let mut s = fs::OpenOptions::new().write(true).create_new(true).open(&f).map_err(|x| texte(if x.kind() == std::io::ErrorKind::AlreadyExists { "existe-trace" } else { "envoi" }))?;
            let ecrit = s.write_all(fit).and_then(|_| s.sync_all());
            drop(s);
            if ecrit.is_err() || !fs::read(&f).is_ok_and(|x| x == fit) {
                let _ = fs::remove_file(&f); // ce fichier vient d'être créé par nous
                return Err(texte("envoi"));
            }
            av(1.0);
            return Ok(());
        }
        let m = self.garmin_mtp()?;
        if m.lister_dans("NewFiles")?.ok_or_else(|| texte("parcours"))?.iter().any(|o| meme_nom(&o.nom, nom)) { return Err(texte("existe-trace")) }
        if octets + 2_000_000 >= m.place()?.1 { return Err(texte("place")) }
        m.ecrire(Some("NewFiles"), nom, octets, &mut &fit[..], &mut |fait| pas(annule, av, fait, octets)).map_err(|e| if e == Souci::Annule { e } else { texte("envoi") })?;
        if !m.lister_dans("NewFiles")?.unwrap_or_default().iter().any(|o| meme_nom(&o.nom, nom) && o.octets == octets) { return Err(texte("envoi")) }
        Ok(())
    }

    /// Relit le fichier et ne le supprime que s'il est identique à celui qui a été montré à l'utilisateur.
    pub fn supprimer_trace(&self, t: &TraceMontre) -> Res<()> {
        let _seul = self.occupe.lock().unwrap_or_else(|e| e.into_inner());
        let Some(contenu) = t.contenu.as_ref().filter(|_| est_trace(&t.fichier) && DOSSIERS_TRACES.contains(&t.dossier)) else { return Err(texte("nom-trace")) };
        if let Some(d) = self.disque().and_then(|v| v.dossier) {
            let f = d.join(t.dossier).join(&t.fichier);
            if !fs::read(&f).is_ok_and(|x| x == *contenu) { return Err(texte("change")) }
            return fs::remove_file(f).map_err(|_| texte("suppression"));
        }
        let m = self.garmin_mtp()?;
        let present = |l: Option<Vec<Objet>>| l.unwrap_or_default().into_iter().find(|o| o.nom == t.fichier && o.octets == t.octets);
        let o = present(m.lister_dans(t.dossier)?).ok_or_else(|| texte("change"))?;
        if lire_trace(&*m, &o).as_ref() != Some(contenu) { return Err(texte("change")) }
        m.supprimer(&o).map_err(|_| texte("suppression"))?;
        if m.lister_dans(t.dossier)?.unwrap_or_default().iter().any(|x| x.id == o.id && x.nom == o.nom) { return Err(texte("suppression")) }
        Ok(())
    }

    fn garmin_mtp(&self) -> Res<Box<dyn Mtp>> {
        let m = (self.ouvrir)()?.ok_or_else(|| texte("absente"))?;
        if m.marque() != Marque::Garmin { return Err(texte("modele")) }
        Ok(m)
    }

    // Appareils montés comme un disque (Edge, GPSMAP, eTrex, montres plus anciennes)

    fn disque(&self) -> Option<Etat> {
        disques(self.racines.as_deref()).into_iter().find_map(|v| {
            let d = v.join("Garmin");
            let xml = fs::read(d.join("GarminDevice.xml")).ok()?;
            let xml = String::from_utf8_lossy(&xml).into_owned();
            let nom = xml.split_once("<Description>").and_then(|x| x.1.split_once('<')).map(|x| x.0.trim().to_string()).filter(|n| !n.is_empty()).unwrap_or_else(|| "Garmin".into());
            let cartes = fs::read_dir(&d).ok()?.flatten().filter(|e| e.file_type().is_ok_and(|t| t.is_file()))
                .filter_map(|e| Some(Carte { octets: e.metadata().ok()?.len(), fichier: e.file_name().into_string().ok()? }))
                .filter(|c| est_img(&c.fichier) && !c.fichier.starts_with('.')).collect();
            Some(Etat::new(Marque::Garmin, nom, fs4::total_space(&v).unwrap_or(0), fs4::available_space(&v).unwrap_or(0), cartes, Some(d)))
        })
    }
}

/// `None` si la lecture échoue ou reste incomplète.
fn lire_trace(m: &dyn Mtp, o: &Objet) -> Option<Vec<u8>> {
    let mut d = Vec::new();
    m.lire(o, &mut d, &mut |_| Ok(())).ok()?;
    (d.len() as u64 == o.octets).then_some(d)
}
fn est_img(n: &str) -> bool { n.to_lowercase().ends_with(".img") }
fn meme_nom(a: &str, b: &str) -> bool { a.to_lowercase() == b.to_lowercase() }

struct Effacer(PathBuf);
impl Drop for Effacer { fn drop(&mut self) { let _ = fs::remove_file(&self.0); } }

fn pas(annule: &AtomicBool, av: Av, fait: u64, total: u64) -> Res<()> {
    if annule.load(std::sync::atomic::Ordering::Relaxed) { return Err(Souci::Annule) }
    av(fait as f64 / total.max(1) as f64);
    Ok(())
}

pub(crate) fn transvaser(e: &mut dyn Read, s: &mut dyn Write, avance: &mut dyn FnMut(u64) -> Res<()>) -> Res<()> {
    let (mut t, mut fait) = (vec![0; 4 << 20], 0);
    loop {
        let n = e.read(&mut t)?;
        if n == 0 { return Ok(()) }
        s.write_all(&t[..n])?;
        fait += n as u64;
        avance(fait)?;
    }
}

/// Le fichier doit figurer dans la liste du dossier, sous ce nom exact et avec cette taille.
fn sur_disque(d: &Path, c: &Carte) -> Res<PathBuf> {
    fs::read_dir(d)?.flatten().find(|e| e.file_name().to_str() == Some(&c.fichier) && e.file_type().is_ok_and(|t| t.is_file()) && e.metadata().is_ok_and(|m| m.len() == c.octets))
        .map(|e| e.path()).ok_or_else(|| texte("introuvable"))
}
fn sur_mtp(m: &dyn Mtp, c: &Carte) -> Res<Objet> {
    m.lister()?.into_iter().find(|o| o.nom == c.fichier && o.octets == c.octets).ok_or_else(|| texte("introuvable"))
}

fn copier_sur_disque(c: &CarteFaite, v: &Etat, annule: &AtomicBool, av: Av) -> Res<()> {
    let d = v.dossier.as_ref().ok_or_else(|| texte("absente"))?;
    if v.cartes.iter().any(|x| meme_nom(&x.fichier, &c.nom_montre)) { return Err(texte("existe")) }
    if c.octets + 50_000_000 >= v.libre { return Err(texte("place")) }
    let mut e = fs::File::open(&c.fichier)?;
    let f = d.join(&c.nom_montre);
    // `create_new` : le système refuse lui-même d'ouvrir un fichier déjà présent.
    let mut s = fs::OpenOptions::new().write(true).create_new(true).open(&f).map_err(|x| texte(if x.kind() == std::io::ErrorKind::AlreadyExists { "existe" } else { "envoi" }))?;
    let r = (|| {
        let (mut t, mut fait) = (vec![0; 4 << 20], 0);
        loop {
            let n = e.read(&mut t)?;
            if n == 0 { break }
            s.write_all(&t[..n])?;
            s.sync_data()?; // l'avancement affiché correspond à ce qui est vraiment écrit
            fait += n as u64;
            pas(annule, av, fait, c.octets)?;
        }
        s.sync_all()?;
        if s.metadata()?.len() == c.octets { Ok(()) } else { Err(Souci::new("")) }
    })();
    drop(s);
    r.map_err(|x: Souci| {
        let _ = fs::remove_file(&f); // ne laisse pas de carte incomplète ; c'est nous qui venons de créer ce fichier
        if x == Souci::Annule { x } else { texte("envoi") }
    })
}

/// Racines à examiner : les lettres de lecteur sous Windows.
fn disques(racines: Option<&Path>) -> Vec<PathBuf> {
    if let Some(r) = racines { return fs::read_dir(r).map(|l| l.flatten().map(|e| e.path()).collect()).unwrap_or_default() }
    #[cfg(windows)]
    {
        use windows::Win32::Storage::FileSystem::{GetDriveTypeW, GetLogicalDrives};
        let m = unsafe { GetLogicalDrives() };
        // Lecteurs amovibles (2) et fixes (3) seulement : un lecteur réseau absent bloquerait la recherche.
        (0..26u8).filter(|i| m >> i & 1 == 1).map(|i| format!("{}:\\", (b'A' + i) as char))
            .filter(|l| matches!(unsafe { GetDriveTypeW(&windows_core::HSTRING::from(l)) }, 2 | 3)).map(PathBuf::from).collect()
    }
    #[cfg(not(windows))]
    { Vec::new() }
}

pub fn texte(code: &str) -> Souci {
    Souci::new(match code {
        "absente" => "L'appareil n'est pas branché.",
        "occupee" => "L'appareil est branché mais ne répond pas. Ferme Garmin Express ou Polar FlowSync, puis débranche-le et rebranche-le.",
        "modele" => "Cette carte n'est pas faite pour l'appareil branché.",
        "existe" => "Une carte porte déjà ce nom sur l'appareil.",
        "existe-trace" => "Ce tracé attend déjà sur l'appareil. Débranche-le pour qu'il l'enregistre, ou change le nom du tracé.",
        "parcours" => "Cet appareil n'accepte pas les parcours par USB.",
        "nom-trace" => "Ce fichier n'est pas un parcours que Mapaqui peut envoyer ou supprimer.",
        "change" => "Ce tracé a changé ou n'est plus sur l'appareil. La liste vient d'être relue : vérifie, puis réessaie.",
        "place" => "Il n'y a pas assez de place sur l'appareil.",
        "verification" => "La copie semble incomplète. Supprime la carte de l'appareil, puis renvoie-la.",
        "introuvable" => "Cette carte n'est plus sur l'appareil.",
        "nom" => "Ce fichier est protégé : c'est un fond livré par Garmin, ou ce n'est pas une carte.",
        "lecture" => "La copie vers le PC a échoué. Rebranche l'appareil, puis réessaie.",
        "suppression" => "L'appareil a refusé la suppression.",
        _ => "La liaison avec l'appareil a été interrompue. Rebranche-le, puis réessaie.",
    })
}

/// Une image de carte Garmin porte « DSKIMG » à l'octet 16 : évite d'envoyer une image disque au hasard.
pub fn est_une_carte(f: &Path) -> bool {
    let mut t = [0; 22];
    fs::File::open(f).and_then(|mut x| x.read_exact(&mut t)).is_ok() && &t[16..] == b"DSKIMG" && outils::taille(f) < crate::grande::CARTE_MAX
}
