//! « Mes tracés » rangés sur le PC, et réglages des cartes créées pour pouvoir les refaire. Mêmes règles que `Bibliotheque.swift`.
use crate::{chemins, options::Options, relief::ecrire_entier, trace::{Activite, Point, Trace}, zone::Zone, Res};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

fn maintenant() -> u64 { std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs()) }

/// Tracé rangé sur le PC, avec ses étapes : il se rouvre tel qu'il a été dessiné. `date` en secondes depuis 1970.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TraceGardee {
    pub id: String,
    pub nom: String,
    pub activite: Activite,
    #[serde(default)]
    pub date: u64,
    #[serde(default)]
    pub distance: f64,
    #[serde(default)]
    pub montee: Option<f64>,
    #[serde(default)]
    pub descente: Option<f64>,
    pub etapes: Vec<Point>,
    pub troncons: Vec<Vec<Point>>,
}
impl TraceGardee {
    /// Date, distance et dénivelé recalculés : la page n'envoie que le dessin.
    pub fn completer(mut self) -> TraceGardee {
        let t = Trace { nom: self.nom.clone(), points: chemins::assembler(&self.troncons) };
        self.date = maintenant();
        self.distance = t.distance();
        (self.montee, self.descente) = t.denivele().map_or((None, None), |(m, d)| (Some(m), Some(d)));
        self
    }
}

pub struct Bibliotheque { pub dossier: PathBuf }
impl Bibliotheque {
    pub fn dans(parent: &Path) -> Bibliotheque { Bibliotheque { dossier: parent.join("traces") } }
    fn fichier(&self, id: &str) -> PathBuf { self.dossier.join(format!("{}.json", id.chars().filter(|c| c.is_ascii_alphanumeric() || *c == '-').collect::<String>())) }

    /// Du plus récent au plus ancien. Un fichier abîmé est ignoré.
    pub fn liste(&self) -> Vec<TraceGardee> {
        let mut l: Vec<TraceGardee> = std::fs::read_dir(&self.dossier).into_iter().flatten().flatten()
            .filter(|e| e.path().extension().is_some_and(|x| x == "json"))
            .filter_map(|e| serde_json::from_slice(&std::fs::read(e.path()).ok()?).ok())
            .collect();
        l.sort_by(|a, b| b.date.cmp(&a.date));
        l
    }
    pub fn garder(&self, t: &TraceGardee) -> Res<()> {
        std::fs::create_dir_all(&self.dossier)?;
        ecrire_entier(&self.fichier(&t.id), &serde_json::to_vec(t).unwrap_or_default());
        if self.fichier(&t.id).exists() { Ok(()) } else { Err(crate::Souci::new("Le tracé n'a pas pu être enregistré sur le PC.")) }
    }
    pub fn oublier(&self, id: &str) -> Res<()> {
        let f = self.fichier(id);
        if f.exists() { std::fs::remove_file(f)? }
        Ok(())
    }
}

/// Réglages d'une carte créée, pour pouvoir la refaire plus tard avec des données à jour.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct FicheCarte {
    pub nom: String,
    /// Zone libre, ou identifiant d'un pays ou d'une région.
    pub zone: Option<Zone>,
    pub region: Option<String>,
    pub theme: String,
    pub options: Options,
    pub date: u64,
    /// Plus de six mois : les chemins et les commerces ont souvent changé.
    #[serde(default, skip_deserializing)]
    pub ancienne: bool,
}
pub const AGE_MAX: u64 = 182 * 86_400;
impl FicheCarte {
    pub fn new(nom: &str, zone: Option<Zone>, region: Option<String>, theme: &str, options: &Options) -> FicheCarte {
        FicheCarte { nom: nom.into(), zone, region, theme: theme.into(), options: options.clone(), date: maintenant(), ancienne: false }
    }
    /// Fiches rangées par nom de fichier sur l'appareil (« TM_Fenouilledes.img »).
    pub fn lire(parent: &Path) -> BTreeMap<String, FicheCarte> {
        let mut l: BTreeMap<String, FicheCarte> = std::fs::read(parent.join("cartes.json")).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default();
        let n = maintenant();
        for f in l.values_mut() { f.ancienne = n.saturating_sub(f.date) > AGE_MAX }
        l
    }
    pub fn garder(&self, nom_montre: &str, parent: &Path) {
        let mut l = Self::lire(parent);
        l.insert(nom_montre.into(), self.clone());
        if let Ok(d) = serde_json::to_vec(&l) { ecrire_entier(&parent.join("cartes.json"), &d) }
    }
}

#[cfg(test)]
mod essais {
    use super::*;
    #[test]
    fn mes_traces_et_fiches() {
        let d = std::env::temp_dir().join(format!("mapaqui-biblio-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        let b = Bibliotheque::dans(&d);
        assert!(b.liste().is_empty());
        let p: Vec<Point> = (0..=100).map(|i| Point { lat: 42.8 + i as f64 * 9e-5, lon: 2.5, ele: Some(100.0 + i as f64) }).collect();
        let mut g = TraceGardee { id: "un-1".into(), nom: "Tour".into(), activite: Activite::Vtt, date: 0, distance: 0.0, montee: None, descente: None, etapes: vec![p[0], p[100]], troncons: vec![p[..51].to_vec(), p[50..].to_vec()] }.completer();
        assert!((g.distance - 1000.0).abs() < 5.0 && g.montee == Some(100.0));
        b.garder(&g).unwrap();
        g.nom = "Tour du pic".into(); b.garder(&g).unwrap();
        let mut autre = g.clone(); autre.id = "deux".into(); autre.date -= 86_400; b.garder(&autre).unwrap();
        std::fs::write(b.dossier.join("abime.json"), "abîmé").unwrap();
        assert_eq!(b.liste().iter().map(|x| x.id.as_str()).collect::<Vec<_>>(), ["un-1", "deux"]);
        let relu = &b.liste()[0]; // les nombres relus peuvent différer au quinzième chiffre
        assert!(relu.nom == g.nom && relu.troncons.len() == 2 && relu.troncons[1].len() == 51 && (relu.distance - g.distance).abs() < 1e-6 && relu.troncons[1][50].distance(&g.troncons[1][50]) < 1e-6);
        b.oublier("un-1").unwrap(); b.oublier("../cartes").unwrap();
        assert_eq!(b.liste().len(), 1);
        let mut f = FicheCarte::new("Fenouillèdes", Some(Zone::new(2.44, 42.76, 2.56, 42.85)), None, "trail", &Options::default());
        f.date -= 200 * 86_400;
        f.garder("TM_Fenouilledes.img", &d);
        FicheCarte::new("Andorre", None, Some("andorra".into()), "rando", &Options::default()).garder("TM_Andorre.img", &d);
        let l = FicheCarte::lire(&d);
        assert!(l["TM_Fenouilledes.img"].ancienne && !l["TM_Andorre.img"].ancienne && l["TM_Andorre.img"].region.as_deref() == Some("andorra"));
        let _ = std::fs::remove_dir_all(&d);
    }
}
