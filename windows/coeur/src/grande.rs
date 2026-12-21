//! Pays et régions : fichier complet d'OpenStreetMap, découpé, enrichi du relief, puis assemblé.
//! Chaque étape garde son résultat : changer de style ne refait que la dernière.
use crate::{fabrique, options::Options, outils, pbf, relief, theme::{self, Theme}, zone::Zone, CarteFaite, Etape, Res, Souci, Suivi};
use md5::{Digest, Md5};
use serde::{Deserialize, Serialize};
use std::fs;
use std::io::{Read, Seek, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct Region {
    pub id: String,
    pub nom: String,
    pub chemin: String,
    /// Numéro stable : il identifie les morceaux de cette carte sur la montre.
    pub num: u32,
    pub parent: Option<String>,
    pub continent: Option<String>,
    /// `false` là où les noms sont écrits dans un autre alphabet.
    pub latin: Option<bool>,
    /// Contours simplifiés : liste d'anneaux [longitude, latitude].
    pub contours: Vec<Vec<[f64; 2]>>,
}
impl Region {
    pub fn toutes(ressources: &Path) -> Vec<Region> {
        fs::read(ressources.join("regions.json")).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default()
    }
    pub fn emprise(&self) -> Zone {
        let bornes = |p: &mut dyn Iterator<Item = &[f64; 2]>| p.fold((f64::MAX, f64::MAX, f64::MIN, f64::MIN), |b, q| (b.0.min(q[0]), b.1.min(q[1]), b.2.max(q[0]), b.3.max(q[1])));
        let mut b = bornes(&mut self.contours.iter().flatten());
        // De part et d'autre du 180e méridien (Fidji, Russie…) : on cadre sur le côté du plus grand morceau.
        if self.contours.len() > 1 && b.2 - b.0 > 180.0 {
            let x = self.contours[0].first().map_or(0.0, |q| q[0]);
            b = bornes(&mut self.contours.iter().filter(|c| c.first().map_or(0.0, |q| q[0]) * x > 0.0).flatten());
        }
        if b.0 > b.2 { return Zone::new(0.0, 0.0, 1.0, 1.0) }
        Zone::new(b.0, b.1, b.2, b.3)
    }
    /// Grand territoire : courbes plus espacées par défaut, pour tenir dans la montre.
    pub fn vaste(&self) -> bool { self.emprise().surface_km2() > 150_000.0 }
    fn url(&self) -> String { format!("https://download.geofabrik.de/{}-latest.osm.pbf", self.chemin) }
    /// Numéros de morceaux propres à chaque région, pour que plusieurs cartes cohabitent sur la montre.
    fn numero(&self) -> u32 { 58_000_001 + self.num * 3000 }
}

/// Ce qui est déjà sur le PC pour une région, et ce qui reste à télécharger.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EtatRegion {
    pub octets_a_telecharger: u64,
    pub pretes: bool,
    /// Date des données, en secondes depuis 1970.
    pub date: Option<u64>,
    pub octets_source: u64,
    pub trop_grande: bool,
}
/// Au-delà, la carte dépasserait à coup sûr les 4 Go qu'une montre accepte.
const SOURCE_MAX: u64 = 8_000_000_000;
pub const CARTE_MAX: u64 = 4_290_000_000;

pub struct GrandeCarte<'a> { pub ressources: &'a Path, pub travail: &'a Path }

impl GrandeCarte<'_> {
    fn altitudes(&self) -> PathBuf { self.travail.join("donnees").join("altitudes") }
    fn dossier(&self, r: &Region) -> PathBuf { self.travail.join("donnees").join(&r.id) }
    fn morceaux(&self, r: &Region) -> PathBuf { self.dossier(r).join("morceaux") }

    /// Régions dont les données sont déjà prêtes sur ce PC.
    pub fn pretes(&self, r: &[Region]) -> Vec<String> { r.iter().filter(|r| fini(&self.morceaux(r))).map(|r| r.id.clone()).collect() }

    pub fn etat(&self, r: &Region) -> EtatRegion {
        let m = self.morceaux(r);
        if fini(&m) {
            let date = fs::metadata(m.join("fini")).and_then(|m| m.modified()).ok().and_then(|d| d.duration_since(std::time::UNIX_EPOCH).ok()).map(|d| d.as_secs());
            return EtatRegion { octets_a_telecharger: 0, pretes: true, date, octets_source: 0, trop_grande: false };
        }
        let total = tete(r).0;
        let d = self.dossier(r);
        let deja = outils::taille(&d.join("source.osm.pbf")).max(outils::taille(&d.join("source.osm.pbf.partiel")));
        EtatRegion { octets_a_telecharger: total.saturating_sub(deja), pretes: false, date: None, octets_source: total, trop_grande: total > SOURCE_MAX }
    }

    /// Efface les données d'une région (elles pourront être retéléchargées).
    pub fn oublier(&self, r: &Region) { let _ = fs::remove_dir_all(self.dossier(r)); }

    pub fn creer(&self, nom: &str, r: &Region, theme: &Theme, o: &Options, s: &Suivi) -> Res<CarteFaite> {
        fs::create_dir_all(self.dossier(r))?;
        fs::create_dir_all(self.altitudes())?;
        // Deux fabrications simultanées écriraient dans les mêmes fichiers.
        let verrou = fs::OpenOptions::new().create(true).truncate(false).write(true).open(self.dossier(r).join("verrou"))?;
        if verrou.try_lock().is_err() { return Err(Souci::new(format!("« {} » est déjà en cours de préparation sur ce PC. Attends la fin, puis réessaie.", r.nom))) }
        if !fini(&self.morceaux(r)) {
            self.telecharger(r, s)?;
            self.decouper(r, s)?;
        }
        let aires = self.lire_aires(r)?;
        let rel = if o.courbes { Some(self.calculer_relief(r, &aires, o.equidistance, s)?) } else { None };
        self.assembler(nom, r, &aires, rel.as_deref(), theme, o, s)
    }

    // 1. Téléchargement, avec reprise

    fn telecharger(&self, r: &Region, s: &Suivi) -> Res<()> {
        let d = self.dossier(r);
        let (fin, partiel, marque) = (d.join("source.osm.pbf"), d.join("source.osm.pbf.partiel"), d.join("version.txt"));
        if fin.exists() { return Ok(()) }
        let (total, version) = tete(r);
        if total > SOURCE_MAX { return Err(Souci::new(format!("« {} » est trop grand pour tenir sur un appareil Garmin. Choisis plutôt une de ses régions.", r.nom))) }
        if total == 0 { return Err(Souci::new("Le serveur Geofabrik ne répond pas. Vérifie ta connexion Internet, puis réessaie.")) }
        // Le fichier change chaque jour : on ne reprend un téléchargement que si c'est encore le même.
        if fs::read_to_string(&marque).ok().as_deref() != Some(&version) || outils::taille(&partiel) > total { let _ = fs::remove_file(&partiel); }
        fs::write(&marque, &version)?;
        let (libre, besoin) = (outils::libre(&d), total * 4 + 2_000_000_000);
        if libre.saturating_add(outils::taille(&partiel)) <= besoin {
            return Err(Souci::new(format!("Il faut environ {} Go libres sur le PC pour cette carte, et il en reste {}.", besoin / 1_000_000_000, libre / 1_000_000_000)));
        }
        let mut essai = 0;
        while outils::taille(&partiel) < total {
            s.verifier()?;
            if essai >= 20 { return Err(Souci::new("Le téléchargement s'est interrompu. Relance la création : il reprendra où il s'est arrêté.")) }
            let avant = outils::taille(&partiel);
            if let Err(e) = recevoir(&r.url(), &partiel, total, s) { if e == Souci::Annule { return Err(e) } }
            if outils::taille(&partiel) < total {
                essai = if outils::taille(&partiel) > avant + 10_000_000 { 1 } else { essai + 1 }; // ça avance : on ne compte pas les coupures
                outils::pause(s.annule, (5 * essai).min(60))?;
            }
        }
        // Contrôle d'intégrité publié par Geofabrik.
        let attendu = outils::web().get(&(r.url() + ".md5")).call().ok().and_then(|x| x.into_string().ok()).unwrap_or_default();
        if attendu.len() < 32 { return Err(Souci::new("Le serveur Geofabrik ne répond pas. Relance la création : le téléchargement est gardé.")) }
        let (mut f, mut h, mut t) = (fs::File::open(&partiel)?, Md5::new(), vec![0; 4 << 20]);
        loop { s.verifier()?; let n = f.read(&mut t)?; if n == 0 { break } h.update(&t[..n]) }
        drop(f);
        let obtenu: String = h.finalize().iter().map(|o| format!("{o:02x}")).collect();
        if !attendu.to_lowercase().starts_with(&obtenu) {
            let _ = fs::remove_file(&partiel);
            return Err(Souci::new("Le fichier téléchargé est abîmé ou a été mis à jour entre-temps. Relance la création."));
        }
        Ok(fs::rename(partiel, fin)?)
    }

    // 2. Découpage

    fn decouper(&self, r: &Region, s: &Suivi) -> Res<()> {
        let d = self.morceaux(r);
        if d.exists() { fs::remove_dir_all(&d)? }
        fs::create_dir_all(&d)?;
        let source = self.dossier(r).join("source.osm.pbf");
        let total = outils::taille(&source) as f64;
        let mesure = || {
            let o: u64 = lister(&d).iter().filter(|f| f.extension().is_some_and(|e| e == "pbf")).map(|f| outils::taille(f)).sum();
            s.dire(Etape::Decoupe, (0.4 + 0.6 * o as f64 / total).min(0.99));
        };
        mesure();
        let (ok, sortie) = outils::lancer(fabrique::java(self.ressources).current_dir(&d)
            .args([&format!("-Xmx{}g", outils::memoire()), "-jar"]).arg(self.ressources.join("splitter").join("splitter.jar"))
            .args([&format!("--mapid={}", r.numero()), "--max-nodes=1000000", "--output-dir=.", "../source.osm.pbf"]), s.annule, mesure)?;
        if !ok || !d.join("areas.list").exists() { return Err(Souci::new(format!("Le découpage de la carte a échoué.\n{}", outils::fin_de(&sortie, 500)))) }
        fs::write(d.join("fini"), "")?;
        let _ = fs::remove_file(source); // les morceaux le remplacent
        Ok(())
    }

    fn lire_aires(&self, r: &Region) -> Res<Vec<(String, Zone)>> {
        Ok(aires(&fs::read_to_string(self.morceaux(r).join("areas.list"))?))
    }

    // 3. Relief

    fn calculer_relief(&self, r: &Region, aires: &[(String, Zone)], pas: i64, s: &Suivi) -> Res<PathBuf> {
        let d = self.dossier(r).join(format!("relief-{pas}"));
        if fini(&d) { return Ok(d) }
        fs::create_dir_all(&d)?;
        // Un morceau déjà calculé n'est pas refait après une interruption.
        let reste: Vec<_> = aires.iter().filter(|a| !d.join(&a.0).exists()).collect();
        let faits = AtomicUsize::new(aires.len() - reste.len());
        s.dire(Etape::Relief, 0.0);
        relief::en_parallele(&reste, outils::coeurs().saturating_sub(4).max(2), |a| {
            let c = relief::courbes_par_blocs(&a.1, &r.contours, pas, 0.25, &self.altitudes(), s.annule)?;
            relief::ecrire_entier(&d.join(&a.0), &pbf::blocs(&c)?);
            s.dire(Etape::Relief, (faits.fetch_add(1, Ordering::SeqCst) + 1) as f64 / aires.len().max(1) as f64);
            Ok(())
        })?;
        if aires.iter().any(|a| !d.join(&a.0).exists()) { return Err(Souci::new("Le relief n'a pas pu être enregistré. Vérifie la place libre sur le PC, puis réessaie.")) }
        fs::write(d.join("fini"), "")?;
        Ok(d)
    }

    // 4. Assemblage

    #[allow(clippy::too_many_arguments)]
    fn assembler(&self, nom: &str, r: &Region, aires: &[(String, Zone)], relief: Option<&Path>, theme: &Theme, o: &Options, s: &Suivi) -> Res<CarteFaite> {
        let atelier = fabrique::Atelier::new(self.travail)?;
        let a = &atelier.0;
        let (famille, t, memoire) = (8100 + r.num, fabrique::titre(nom), outils::memoire());
        theme::ecrire(theme, o, &self.ressources.join("style"), a, famille)?;
        let mut c = format!("\
latin1
lower-case
route
order-by-decreasing-area
add-pois-to-areas
generate-sea: {}
family-id: {famille}
product-id: 1
family-name: {t}
series-name: {t}
area-name: {t}
draw-priority: 28
copyright-message: OpenStreetMap contributors
name-tag-list: {}
style-file: style
output-dir: .
max-jobs: {}
gmapsupp
", fabrique::MER, fabrique::noms(r.latin.unwrap_or(true)), outils::coeurs().saturating_sub(2).min(memoire as usize * 2 / 3).max(1));
        let place: u64 = lister(&self.morceaux(r)).iter().map(|f| outils::taille(f)).sum();
        if outils::libre(a) < place * 3 + 500_000_000 { return Err(Souci::new("Il n'y a pas assez de place sur le PC pour fabriquer cette carte.")) }
        for (id, _) in aires {
            s.verifier()?;
            let (de, vers) = (self.morceaux(r).join(format!("{id}.osm.pbf")), a.join(format!("{id}.osm.pbf")));
            if !de.exists() { continue }
            fs::copy(&de, &vers)?;
            if let Some(x) = relief.and_then(|d| fs::read(d.join(id)).ok()) { fs::OpenOptions::new().append(true).open(&vers)?.write_all(&x)? }
            c += &format!("mapname: {id}\ndescription: {t}\ninput-file: {id}.osm.pbf\n");
        }
        c += "input-file: theme.txt\n";
        let n = aires.len().max(1) as f64;
        s.dire(Etape::Fabrication, 0.0);
        let (img, octets) = fabrique::mkgmap(self.ressources, a, memoire, &c, s, || {
            s.dire(Etape::Fabrication, 0.95 * aires.iter().filter(|x| a.join(format!("{}.img", x.0)).exists()).count() as f64 / n)
        })?;
        if octets >= CARTE_MAX {
            return Err(Souci::new(format!("La carte ferait {},{} Go : les appareils Garmin n'acceptent pas de fichier de plus de 4 Go. Désactive les bâtiments ou espace les courbes de niveau.", octets / 1_000_000_000, octets / 100_000_000 % 10)));
        }
        let f = fabrique::ranger(&img, self.travail, nom, octets)?;
        s.dire(Etape::Fabrication, 1.0);
        Ok(f)
    }
}

fn fini(d: &Path) -> bool { d.join("fini").exists() }
fn lister(d: &Path) -> Vec<PathBuf> { fs::read_dir(d).map(|l| l.flatten().map(|e| e.path()).collect()).unwrap_or_default() }

/// « 58000001: 1900544,409600 to 1978368,444416 », en unités Garmin (360° = 2^24)
fn aires(t: &str) -> Vec<(String, Zone)> {
    t.lines().filter(|l| !l.starts_with('#')).filter_map(|l| {
        let (id, suite) = l.split_once(':')?;
        let n: Vec<f64> = suite.split(|c: char| c != '-' && !c.is_ascii_digit()).filter_map(|x| x.parse::<f64>().ok()).map(|x| x * 360.0 / 16_777_216.0).collect();
        (n.len() == 4).then(|| (id.to_string(), Zone::new(n[1], n[0], n[3], n[2])))
    }).collect()
}

/// Taille et version du fichier chez Geofabrik ; taille nulle si le serveur ne répond pas.
fn tete(r: &Region) -> (u64, String) {
    match outils::web().head(&r.url()).timeout(std::time::Duration::from_secs(20)).call() {
        Ok(x) => (x.header("Content-Length").and_then(|l| l.parse().ok()).unwrap_or(0), x.header("Last-Modified").unwrap_or("").to_string()),
        Err(_) => (0, String::new()),
    }
}

/// Télécharge la suite du fichier, jusqu'au bout ou jusqu'à la prochaine coupure.
fn recevoir(url: &str, partiel: &Path, total: u64, s: &Suivi) -> Res<()> {
    let mut f = fs::OpenOptions::new().create(true).truncate(false).write(true).open(partiel)?;
    let mut deja = f.seek(std::io::SeekFrom::End(0))?;
    let mut q = outils::web().get(url);
    if deja > 0 { q = q.set("Range", &format!("bytes={deja}-")) }
    let r = q.call().map_err(|_| Souci::new("réseau"))?;
    if deja > 0 && r.status() != 206 { f.set_len(0)?; f.rewind()?; deja = 0 } // le serveur renvoie tout
    let (mut l, mut t) = (r.into_reader().take(total - deja), vec![0; 1 << 18]);
    loop {
        s.verifier()?;
        let n = l.read(&mut t)?;
        if n == 0 { return Ok(()) }
        f.write_all(&t[..n])?;
        deja += n as u64;
        s.dire(Etape::Donnees, deja as f64 / total as f64);
    }
}

#[cfg(test)]
#[test]
fn lecture_des_aires() {
    let a = aires("# List\n58000001: 1900544,-409600 to 1978368,444416\n#   : 1,2 to 3,4\n");
    assert_eq!(a.len(), 1);
    assert!((a[0].1.sud - 40.78125).abs() < 1e-6 && a[0].1.ouest < 0.0);
}
