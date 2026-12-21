//! Zone libre : données demandées à OpenStreetMap, relief, puis fabrication avec mkgmap.
use crate::{options::Options, osm, outils, relief::{Courbe, Relief}, theme::{self, Theme}, zone::Zone, CarteFaite, Etape, Res, Souci, Suivi};
use std::path::{Path, PathBuf};
use std::process::Command;

pub const MER: &str = "multipolygon,extend-sea-sectors,close-gaps=6000,floodblocker";

/// Hors alphabet latin, le nom anglais est bien plus lisible qu'une translittération automatique.
pub fn noms(latin: bool) -> &'static str { if latin { "name:fr,name" } else { "name:fr,name:en,int_name,name:latin,name" } }

/// « Forêt de Boucheville » -> « Foret_de_Boucheville »
pub fn nom_fichier(nom: &str) -> String {
    let plat = outils::sans_accents(nom);
    let s: String = plat.split(|c: char| !c.is_ascii_alphanumeric()).filter(|m| !m.is_empty()).collect::<Vec<_>>().join("_").chars().take(28).collect();
    if s.is_empty() { "Carte".into() } else { s }
}

/// Titre écrit dans la carte : sans accents, et sans les signes qui ont un sens pour mkgmap.
pub(crate) fn titre(nom: &str) -> String {
    outils::sans_accents(nom).chars().filter(|c| !c.is_control() && !"{}".contains(*c)).collect::<String>().trim().to_string()
}

pub(crate) fn java(ressources: &Path) -> Command {
    let mut c = Command::new(ressources.join(if cfg!(windows) { "java/bin/java.exe" } else { "java/bin/java" }));
    for v in ["JAVA_TOOL_OPTIONS", "_JAVA_OPTIONS", "JDK_JAVA_OPTIONS", "CLASSPATH"] { c.env_remove(v); } // réglages d'un autre Java
    c
}

/// Dossier provisoire, effacé à la fin quoi qu'il arrive (`TOPO_GARDER=1` le conserve, pour les diagnostics).
pub(crate) struct Atelier(pub PathBuf);
impl Atelier {
    pub fn new(travail: &Path) -> Res<Atelier> {
        let t = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
        let d = travail.join(format!("atelier-{:x}-{:x}", std::process::id(), t & 0xffff_ffff));
        std::fs::create_dir_all(&d)?;
        Ok(Atelier(d))
    }
}
pub(crate) fn garder() -> bool { std::env::var_os("TOPO_GARDER").is_some() }
impl Drop for Atelier { fn drop(&mut self) { if !garder() { let _ = std::fs::remove_dir_all(&self.0); } } }

/// Lance mkgmap dans l'atelier avec un fichier d'options (tous les chemins y sont relatifs : aucun souci d'accent ou d'espace).
pub(crate) fn mkgmap(ressources: &Path, atelier: &Path, memoire: u64, options: &str, s: &Suivi, mesure: impl FnMut()) -> Res<(PathBuf, u64)> {
    std::fs::write(atelier.join("carte.args"), options)?;
    let (ok, sortie) = outils::lancer(java(ressources).current_dir(atelier)
        .args([&format!("-Xmx{memoire}g"), "-Djava.awt.headless=true", "-jar"]).arg(ressources.join("mkgmap").join("mkgmap.jar")).args(["-c", "carte.args"]), s.annule, mesure)?;
    if garder() { let _ = std::fs::write(atelier.join("mkgmap.log"), &sortie); }
    let img = atelier.join("gmapsupp.img");
    let o = outils::taille(&img);
    if !ok || o == 0 || (sortie.contains("MapFailedExceptions: ") && !sortie.contains("MapFailedExceptions: 0")) {
        return Err(Souci::new(format!("La fabrication de la carte a échoué.\n{}", outils::fin_de(&sortie, 700))));
    }
    Ok((img, o))
}

/// Range la carte terminée dans le dossier de travail, à la place de l'ancienne du même nom.
pub(crate) fn ranger(img: &Path, travail: &Path, nom: &str, octets: u64) -> Res<CarteFaite> {
    let nom_montre = format!("TM_{}.img", nom_fichier(nom));
    let fichier = travail.join(&nom_montre);
    if fichier.exists() { std::fs::remove_file(&fichier)? }
    std::fs::rename(img, &fichier)?;
    Ok(CarteFaite { fichier, nom: nom.into(), nom_montre, octets })
}

/// `ressources` contient `mkgmap/`, `java/` et `style/`.
pub fn creer(ressources: &Path, travail: &Path, nom: &str, zone: &Zone, theme: &Theme, o: &Options, s: &Suivi) -> Res<CarteFaite> {
    if zone.surface_km2() > Zone::SURFACE_MAX {
        return Err(Souci::new(format!("La zone est trop grande : {} km² pour {} km² au maximum.", zone.surface_km2() as i64, Zone::SURFACE_MAX)));
    }
    let atelier = Atelier::new(travail)?;
    let a = &atelier.0;
    s.dire(Etape::Donnees, 0.0);
    let brut = osm::telecharger(zone, s)?;

    s.dire(Etape::Relief, 0.0);
    let (mut noeuds, mut chemins) = (String::new(), String::new());
    if o.courbes {
        let r = Relief::charger(zone, None, s.annule, &|p| s.dire(Etape::Relief, p * 0.8))?;
        (noeuds, chemins) = Courbe::xml(&r.courbes(o.equidistance, zone, 0.12, 0));
    }
    s.verifier()?;

    s.dire(Etape::Fabrication, 0.1);
    let mut f = std::io::BufWriter::new(std::fs::File::create(a.join("zone.osm"))?);
    osm::fusionner(&brut, zone, &noeuds, &chemins, &mut f)?;
    std::io::Write::flush(&mut f)?;
    drop(f);

    // Numéros propres à chaque nom de carte, stables d'une fabrication à l'autre (les mêmes que sur Mac).
    let h = nom_fichier(nom).bytes().fold(2166136261u32, |h, o| (h ^ o as u32).wrapping_mul(16777619));
    let (famille, numero) = (4000 + h % 4000, 57_000_000 + h % 900_000);
    theme::ecrire(theme, o, &ressources.join("style"), a, famille)?;

    s.dire(Etape::Fabrication, 0.3);
    let t = titre(nom);
    let args = format!("\
gmapsupp
latin1
lower-case
route
index
order-by-decreasing-area
add-pois-to-areas
generate-sea: {MER}
family-id: {famille}
product-id: 1
family-name: {t}
series-name: {t}
area-name: {t}
mapname: {numero}
description: {t}
draw-priority: 28
copyright-message: OpenStreetMap contributors
name-tag-list: {}
style-file: style
output-dir: .
input-file: zone.osm
input-file: theme.txt
", noms(osm::est_latin(&brut)));
    let (img, octets) = mkgmap(ressources, a, 2, &args, s, || {})?;
    let c = ranger(&img, travail, nom, octets)?;
    s.dire(Etape::Fabrication, 1.0);
    Ok(c)
}

#[cfg(test)]
#[test]
fn noms_de_fichier() {
    assert_eq!(nom_fichier("Forêt de Boucheville"), "Foret_de_Boucheville");
    assert_eq!(nom_fichier("../..\\évil:x.img"), "evil_x_img");
    assert_eq!(nom_fichier("東京"), "Carte");
    assert_eq!(nom_fichier("Provence-Alpes-Côte d'Azur et alentours"), "Provence_Alpes_Cote_d_Azur_e");
}
