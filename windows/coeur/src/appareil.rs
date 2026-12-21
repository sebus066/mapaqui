//! Cartes de l'appareil : lire, envoyer, sauvegarder, supprimer.
//!
//! Deux liaisons, comme sur Mac : les appareils montés comme un disque (Edge, GPS) et les autres, en MTP (montres).
//! Toutes les protections sont ici, au-dessus des deux liaisons :
//! - seules les cartes « .img » ajoutées peuvent être touchées, jamais les fonds livrés par Garmin ;
//! - un fichier déjà présent n'est jamais remplacé ;
//! - la taille attendue confirme qu'il s'agit bien du fichier montré à l'utilisateur.
use crate::{outils, CarteFaite, Res, Souci};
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
    fichier.to_lowercase().ends_with(".img") && fichier.len() > 4 && !fichier.starts_with('.') && !de_garmin(fichier)
        && !fichier.chars().any(|c| c.is_control() || "/\\:*?\"<>|".contains(c)) && !nom_court(fichier)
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
    fn ecrire(&self, nom: &str, octets: u64, de: &mut dyn Read, avance: &mut dyn FnMut(u64) -> Res<()>) -> Res<()>;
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
        let r = m.ecrire(nom, octets, &mut fs::File::open(f)?, &mut |fait| pas(annule, av, fait, octets));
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
